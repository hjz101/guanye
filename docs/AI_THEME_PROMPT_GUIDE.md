# 观页（NovelReader）全量自定义主题 AI 生成与创作指南（Schema v5）

> 本文档严格对照 **观页 v0.3.16+** 源码编写：`ThemePack` (**Schema v5**)、`ThemeSurfaceTokens`、`ThemeNineSlice`、`PorcelainBentoCardSurface`（设置中心 & 主题工坊琉璃微光 Bento 卡片引擎）、`ReaderCSSStyleSheet`、`ReaderCSSBoxRenderer`、`ReaderSVGRenderer`、`ThemeIconSlot`（**100 槽位 / 5 分组 + 4 态 Tab 图标**）、`AmbientSoundStore`、`JournalWidgetDefinition`（手帐小组件）、`LaunchAnimationStore`（`.guanyesplash`）、`LoadingAnimationStore`（`.guanyeloader` / `customSticker`）、`ThemeArchiveService`（`.qtheme` / `.qthemeset` / `.qipreset`）、`ThemeHubWeb`（在线主题广场 https://themes.huaiju.xyz）与 `ExternalThemeImportAdapter`（`.red` / `.qitheme` / `.styles`）。
>
> **核心视觉创作铁律：所有视觉部件必须深度贴合主题形象，绝不允许用单调线条、普通直角框或通用符号敷衍！**
> 技术分工采用 **「CSS 为骨架与动效层（优先） × 透明底 PNG 贴纸为主题主体插画层 × 具象 SVG 为轻量辅助层」**：
> - **CSS 负责**：盒模型、圆角、液态玻璃渐变、阴影、字体排版、尺寸定位、日夜变量切换与 `@keyframes` 动效；
> - **透明底 PNG 贴纸负责**：所有具象角色、萌宠、精致手绘物件与主题装饰（全站图标、卡片角花/顶边贴纸、段评气泡、章节标题插画、神评角标、手帐小组件吉祥物、启幕主视觉、加载贴纸动效），像手绘透明水彩贴纸一样自然浮于液态玻璃界面之上；
> - **SVG 负责**：仅在无生图能力（纯文本 JSON 兜底）或需随 `var(--accent)` 自动变色的轻量具象纹饰时使用（且同样必须是**呼应主题的具象造型**，严禁只画 2 条直线应付）。

---

## 一、开箱即用 AI 提示词（按 AI 能力二选一）

### 1.1 首选提示词：生成全量透明贴纸 `.qtheme` 主题包（推荐）

> **适用模型**：具备生图 / 抠图 / Python 脚本打包能力的 AI（如 Gemini、ChatGPT、Claude、Antigravity Agent 等）。可一次性产出包含**统一手绘/插画画风透明 PNG 贴纸**的完整 `.qtheme` 安装包。

````markdown
你是「观页（NovelReader）」iOS 27 液态玻璃阅读器的首席视觉美术与主题架构师。
请根据我指定的主题风格，生成一套**全量自定义、所有装饰都高度贴合主题、可直接导入的 `.qtheme` 完整主题包**。

【我的主题风格需求】
[在这里写你的主题风格描述，例如：玉桂狗晴空奶油风，浅色像软绵云朵与浅天蓝水彩，深色像星夜深蓝梦境，全套配件统一为软萌手绘水彩风的透明底玉桂狗贴纸（茶杯/云朵/星星/小书本挂件元素）]

【视觉美术铁律：禁止单调线条敷衍，全站落地透明主题贴纸！】
1. **严禁敷衍式几何线条**：卡片角花、顶边装饰、章节标题、段评气泡、神评卡片、启幕启动动画、加载动画**一律禁止**只用普通 `border` 折角线、单调直线、空白圆环或通用符号（如 `✦`）应付！每一处视觉位都必须带有鲜明、统一的主题元素与形象。
2. **严禁附带阅读手帐小组件**：`.qtheme` 主题包**不要生成或打包** `widgets/*.guanyewidget.json` 手帐小组件（客户端导入主题时已忽略手帐小组件，避免污染用户的阅读手帐看板）。
3. **「CSS 骨架 × 透明底 PNG 贴纸插画 × SVG 辅助」三维分工**：
   - **CSS 负责骨架与动效（优先）**：用原生 CSS 编写卡片盒模型、液态玻璃渐变、圆角阴影、字体排版、定位缩放、`.dark` / `@media (prefers-color-scheme: dark)` 日夜切换与 `@keyframes` 动画。
   - **透明底 PNG 贴纸负责主体形象（核心必选）**：围绕主题生成一整套**画风完全一致（线稿粗细、笔触质感、配色、光影统一）的真透明背景 PNG（RGBA 透明通道，严禁白底、灰底或假棋盘格底，主体占画布 80%–90%）**，并全部嵌入到以下 7 大视觉位：
     1) **全站交互图标（`iconOverrides` + `assets/icon_*.png`）**：核心槽位（至少底部 6 Tab + 书架/发现/伴读/手帐顶栏与菜单 + 阅读器 HUD + 伴读形象 + 听书/播客/字幕控制台 + 设置中心与外观工坊高频入口，完整支持 **100 槽位**）均配透明底主题贴纸 PNG（`128×128` 或 `256×256`，设 `"useOriginalColors": true`）；未画图槽位填合法 iOS SF Symbols。
     2) **琉璃微光 Bento 卡片自动让位与主题融合（v0.3.16+）**：设置页一级 Bento、5 个二级中心页与主题工坊全部基于 `.studyCard(palette)` 渲染。当主题自带全局壁纸（`backgroundImageFilename`/`darkBackgroundImageFilename`）、`settingsCard.customCSS`/`ornamentCSS`、九宫格或卡片底图时，默认宋瓷釉色自动让位、状态点与徽章对齐主题 `accent`，且命中自定义图标槽位的透明 PNG 贴纸**自动去除背后异色圆底**，确保主题视觉 100% 纯粹。
     2) **卡片角花 / 顶边装饰（`settingsCard.ornamentCSS`）**：在 `.card-ornament` 中通过 `background-image: url("data:image/png;base64,...")` 嵌入压缩后的透明底主题角标贴纸（如角色探头、云朵小杯、花枝印章、武器徽记；推荐 `96–160px`、`10–35 KB`，必须写 `background-size: contain; background-position: center; background-repeat: no-repeat;` 防止拉伸；可选为 `.dark .card-ornament` 替换深色版贴纸）。
     3) **图标底座（`settingsCard.iconBadgeCSS`）**：用 CSS 柔光渐变/描边或透明 PNG 主题徽章底座，烘托未替换为 PNG 的系统符号图标。
     4) **章节标题插画（`chapterTitleCSS`）**：CSS 控制眉题 `.chapter-kicker` 与主标题字体/间距，同时用 `background-image: url("data:image/png;base64,...")` + `background-size: 132px 114px; background-position: bottom center; background-repeat: no-repeat; padding-bottom: 122px;` 在标题下方/上方放置一张透明底主题插画贴纸（推荐 `240–320px`，`18–55 KB`）。
     5) **段评气泡贴纸（`commentBubbleCSS` + `commentStyle`）**：为浅色和深色分别制作透明底主题异形气泡 PNG（如云朵耳气泡、花瓣泡泡、剑气印牌、星月对话泡，`128–192px`，`8–30 KB`），嵌入 `.comment-bubble` 与 `.dark .comment-bubble` 的 `background-image: url("data:image/png;base64,...")`，并配套调好 `commentStyle.bubbleWidth` / `bubbleHeight` / `bubbleTextSize` / `bubbleTextOffsetX` / `bubbleTextOffsetY`，确保评论数字稳稳居中在气泡空白区，不被图案遮挡。
     6) **神评卡片 / 章末热评栏（`godCommentCSS` / `commentStyle.chapterBar.customCSS`）**：CSS 磨砂渐变卡片 + 角落透明底主题小角标 PNG（`background-position: right bottom; background-size: 44px 44px; background-repeat: no-repeat; padding-right: 52px;`）。
     7) **启幕启动动画（`splash/*.guanyesplash`）与加载动画（`loader/*.guanyeloader`）**：
        - 启动动画：`kind: "htmlBundle"`（≤ `256 KB`），用 CSS `@keyframes` 做入场浮现/漂浮/光晕背景，中心用 `<img class="mascot" src="data:image/png;base64,..." />` 展示透明底主题主视觉角色（或直接用 `kind: "animatedImage"` 透明动图，≤ `12 MB`）；
        - 加载动画：**优先用 `kind: "customSticker"`**（直接塞入透明底主题贴纸 `mediaBase64` + `mediaExtension: "png"` + `stickerMotion: "bounce" | "pulse" | "spin"`，≤ `8 MB`）或 `kind: "animatedImage"`（透明多帧 GIF/APNG/WebP），让章节加载变成活泼的主题小贴纸动效！
   - **SVG 仅作轻量辅助**：仅在需随 `var(--accent)` 变色的零星点缀（如星光、飘雪、背景光斑）时使用极简 SVG（≤ 12 KB，上限 32 KB，带 `viewBox`，禁 `<script>` 和外链）。

【全量输出清单（严格遵守 Schema v5 规范）】
1. `theme.json`（`version: 5`，`isBuiltIn: false`）：完整填写 `surfaceTokens`、`chrome`（含 `canvasGlowIntensity`、`backgroundImageFilename`/`darkBackgroundImageFilename`、`defaultCoverLightFilenames`/`defaultCoverDarkFilenames`、`settingsCard`）、`readerPaper`（`linkPaperColors: true` + 日夜双模纸面）、`chapterTitle` + `chapterTitleCSS`、`commentStyle`（含 `chapterBar`）+ `commentBubbleCSS` + `godCommentCSS`、`headerFooter`、`typographyPreset`、`iconOverrides`。
2. `assets/`：浅/深全局壁纸、浅/深阅读纸壁纸、浅/深默认封面池、透明底 PNG 图标集（JSON 内只写纯文件名，不写 `assets/` 前缀）。
3. `splash/*.guanyesplash`、`loader/*.guanyeloader`、`bundle.json`（绑定匹配氛围的内置伴读白噪音 `builtin.ambient.nightRain` / `fireplace` / `oceanWave` / `breezeLeaves` 或 `ambient/` 音频；**不要生成 `widgets/` 手帐小组件**）。
4. 严格校验：
   - 所有透明 PNG 用程序确认含 Alpha 透明通道且无残留纯白底块；
   - 次级墨色 CSS 变量严格写 `var(--ink-secondary)`（不是 `--secondary-ink`）；
   - 浅色正文对比度 ≥ 7:1，深色正文对比度 ≥ 6:1；
   - 打包成标准 ZIP（后缀 `.qtheme`，≤ 128 文件、解压 ≤ 80 MB、禁 `../` 与绝对路径），并输出一份简短的主题配色与素材验收清单。
````

---

### 1.2 兜底提示词：纯文本对话直出单份 JSON（无生图能力时使用）

> **适用模型**：仅能输出纯文本/代码的网页聊天窗口（无法生成 PNG 或打包 ZIP）。即使没有 PNG，也**严禁退化成单调折角线**，必须用 **CSS 骨架 + 主题专属具象多层彩色 SVG** 实现高辨识度装饰！

````markdown
你是「观页（NovelReader）」iOS 27 液态玻璃阅读器的资深主题设计师。
当前为纯文本直出模式，请根据我描述的主题风格，输出**1 份完整合法、可直接粘贴导入的 Schema v5 `theme.json`**（以及可选 `launch.guanyesplash` / `loader.guanyeloader`；**不要**生成阅读手帐小组件）。

【我的主题风格需求】
[在这里写你的主题风格描述]

【严格美术与技术规则（CSS 骨架 + 具象主题多层 SVG，严禁普通线条敷衍！）】
1. **禁止冷冰冰的几何线条**：角花、章节标题、段评气泡、神评卡片、启幕与加载动效**严禁**只画直线、折角边框或空白圆圈！
2. **CSS 为骨架与动效层（优先）**：卡片盒模型、圆角、液态玻璃渐变、阴影、字体、间距、`.dark` 日夜联动与 `@keyframes` 全部用原生 CSS 编写。
3. **具象主题多层彩色 SVG 承担视觉主角**：因为纯文本模式无法附带 PNG 文件，请为以下部位**手写精致、具象、呼应主题的多层彩色内联 SVG**（用 6–25 个 `<path>`/`<circle>`/`<ellipse>`/`<g>` 搭配温暖描边、高光与主体配色画出真实可辨认的主题物件——如云朵小狗耳、樱花花瓣枝、古风印章折扇、猫爪咖啡杯、帆船罗盘、星月魔法瓶，单个 SVG 控制在 1.5–12 KB，上限 32 KB，带清晰 `viewBox`，严禁 `<script>` / `<foreignObject>` / 外链）：
   - **卡片角花 `settingsCard.ornamentCSS`**：通过 `background-image: url("data:image/svg+xml,...")` + `width: 44px; height: 44px; background-size: contain; background-repeat: no-repeat;` 渲染具象主题角标（支持 `.dark .card-ornament` 换色）；
   - **章节标题 `chapterTitleCSS`**：CSS 排版 + 底部/顶部具象主题插画 SVG；
   - **段评气泡 `commentBubbleCSS`**：用具象主题异形轮廓 SVG（如云朵、猫耳、花瓣、印牌）作为气泡底图 + 配套 `svg-cap-insets` 或固定尺寸与 `commentStyle.bubbleTextOffsetX/Y` 保证数字清晰居中；
   - **启幕与加载动效**：CSS 舞台与 `@keyframes` 动效 + 具象主题 SVG 吉祥物/徽章插画。
4. **纯 JSON 强约束**：所有 `*Filename` 图片字段必须填 `null`；用 `canvasGlowIntensity`（`0.35–0.65`）营造柔和光晕氛围；`iconOverrides` 仅填真实存在的 iOS SF Symbols 名称；次级文字变量名为 `var(--ink-secondary)`；浅色对比度 ≥ 7:1、深色 ≥ 6:1；`readerPaper.linkPaperColors: true`；JSON 内无注释无尾逗号；**不要附带阅读手帐小组件**。
````

---

## 二、视觉架构分工矩阵、透明贴纸工艺与渲染优先级

### 2.1 全站 7 大视觉位「禁止线条 vs 透明贴纸 × CSS」标准分工表

| 视觉部位 | ❌ 禁止的敷衍做法 | ✅ 全量 `.qtheme` 首选（CSS 骨架 × 透明底 PNG 贴纸） | ✅ 纯文本 JSON 兜底（CSS × 具象多层 SVG） |
| :--- | :--- | :--- | :--- |
| **1. 卡片盒模型（底色/描边/阴影）** | 刺眼纯黑/纯白实色块 | **`settingsCard.customCSS`**（液态玻璃渐变、柔和描边、圆角、`.dark` 适配）；特殊边框可配 `nineSlice` 九宫格 | 同左（纯 CSS 零开销、120Hz） |
| **2. 卡片角花 / 顶边装饰** | 只画 `border-top`+`border-right` 直角线或 `✦` | **`settingsCard.ornamentCSS`** 内嵌透明底主题角标/顶边贴纸 PNG（`background-image: url("data:image/png;base64,...")` + `background-size: contain`，支持 `.dark` 换图） | `ornamentCSS` 内嵌**具象主题多层彩色 SVG**（云朵/花枝/萌宠探头/古印，非折角线） |
| **3. 图标底座 & 全站 100 图标** | 全部裸系统符号不换样式 | **全站核心槽位用透明底 PNG 贴纸**（`assets/icon_*.png`，`useOriginalColors: true`，Bento 卡片命中自定义图标时自动隐藏异色圆底）；其余 SF Symbol 槽位用 **`settingsCard.iconBadgeCSS`**（柔和玻璃/渐变或透明 PNG 底座框） | `iconOverrides` 选贴合气质的 SF Symbol + `iconBadgeCSS` 定制主题色渐变/印章底座 |
| **4. 章节标题** | 仅一条 `border-bottom` 横线 | **`chapterTitleCSS`**：CSS 眉题/字体排版 + `background-image: url("data:image/png;base64,...")` 放置透明底主题插画（如角色礼盒、山水卷轴、花环，底部或顶部居中） | `chapterTitleCSS`：CSS 排版 + 具象主题多层 SVG 插画（非单调菱形线） |
| **5. 段评气泡** | 单调单色椭圆胶囊 | **`commentBubbleCSS`**：浅/深双模透明底主题异形气泡 PNG（如云朵耳/花瓣/星月/竹简牌）+ `commentStyle` 固定宽高与文字偏移微调 | `commentBubbleCSS`：具象主题异形轮廓多层 SVG 气泡 + `svg-cap-insets` |
| **6. 神评卡片 / 章末热评栏** | 仅一根左竖条 | **`godCommentCSS` / `chapterBar.customCSS`**：CSS 液态玻璃渐变卡片 + 右下/右上角透明底主题小角标 PNG | CSS 渐变卡片 + 具象主题角花 SVG（`chapterBar.decorationSVG` 或 CSS 嵌入） |
| **7. 启幕启动动画 & 加载动画** | 纯文字淡入 / 单调几何转圈 | **启幕**：`htmlBundle` 内嵌 `<img class="mascot" src="data:image/png;base64,...">` + CSS `@keyframes` 跃出/漂浮动效（或透明 GIF/APNG）；<br>**加载**：**首选 `kind: "customSticker"`**（透明 PNG 贴纸 + `bounce`/`pulse`/`spin`）或 `animatedImage`（透明多帧动图） | **启幕 & 加载**：`htmlBundle` 纯 CSS `@keyframes` 舞台 + 具象主题多层彩色 SVG 角色/徽章动效 |

### 2.2 透明底 PNG 主题贴纸制作与压缩红线（防糊、防白边、防超限）

生成透明 PNG 贴纸（如手绘水彩萌宠、古风物件、二次元 Q 版道具、像素徽章）时必须遵守以下工程参数：

1. **真 Alpha 透明通道**：必须导出 32 位 RGBA 透明 PNG（**绝不能带白底、黑底或假灰白棋盘格底**）；抠图后检查边缘无白边/毛刺（建议对半透明边缘做 clean-alpha 或 1px 去溢色）。
2. **全套画风严格统一**：同一主题下的所有贴纸（图标、角花、段评气泡、章节插画、手帐吉祥物、加载贴纸）必须保持**相同的线稿粗细、描边色（如暖棕 `#6E5544` 或墨青 `#1E3538`）、着色笔触（如水彩/赛璐珞/国风工笔）与高光方向**。
3. **构图饱满**：裁掉多余透明空白边，主体居中占画布 **80%–90%**，四周留 **5%–10%** 安全呼吸边距，防止在圆角卡片或 Tab 栏内被裁切。
4. **各视觉位推荐尺寸与压缩体积**：

| 用途 | 存放方式 | 推荐像素 | 单张目标体积 | 引擎硬上限 |
| :--- | :--- | :--- | :--- | :--- |
| 全站图标（`iconOverrides`） | `assets/icon_*.png` | `128×128` 或 `256×256` | `15–65 KB` | ZIP 解压总计 ≤ `80 MB` |
| 卡片角花（`ornamentCSS`） | CSS `data:image/png;base64,...` | `96×96` – `160×160` | `8–35 KB` | 单条 CSS 栅格 ≤ `8 MB`（推荐轻量化） |
| 卡片顶边装饰（`ornamentCSS` + `headerStrip`） | CSS `data:image/png;base64,...` | `480×72` – `640×80` | `12–40 KB` | 同上（高度限幅 `4–36pt`） |
| 图标底座（`iconBadgeCSS`） | CSS `data:image/png;base64,...` | `96×96` – `128×128` | `6–25 KB` | 同上 |
| 章节标题插画（`chapterTitleCSS`） | CSS `data:image/png;base64,...` | `240×200` – `360×280` | `18–55 KB` | 同上 |
| 段评气泡（`commentBubbleCSS` 浅/深） | CSS `data:image/png;base64,...` | `128×96` – `192×140` | `8–28 KB` | 同上（注意气泡中心留白放数字） |
| 神评角标（`godCommentCSS`） | CSS `data:image/png;base64,...` | `96×96` – `128×128` | `8–25 KB` | 同上 |
| 启幕主视觉（`splash/*.guanyesplash`） | `htmlBundle` 嵌 Base64 或 `animatedImage` | `280×280` – `400×360` | `25–120 KB` | `htmlBundle` ≤ `256 KB`；`animatedImage` ≤ `12 MB` |
| 加载贴纸（`loader/*.guanyeloader`） | **`customSticker`** `mediaBase64` 或 `animatedImage` | `160×160` – `256×256` | `15–120 KB` | 媒体 ≤ `8 MB`；`htmlBundle` ≤ `128 KB` |

> **关键防踩坑提示**：
> - `ReaderCSSStyleSheet` 中 `background-size` 默认值是 **`100% 100%`（拉伸铺满）**！因此在 `ornamentCSS`、`chapterTitleCSS`、`godCommentCSS` 嵌入透明贴纸时，**必须显式写 `background-size: contain;`**（或精确 `132px 114px`）与 `background-repeat: no-repeat;`，避免把圆形/角色贴纸压扁！
> - 内嵌在 CSS / HTML / `.guanyesplash` 中的图片**必须写成 Base64 Data URI**（`data:image/png;base64,...` 或 `data:image/webp;base64,...`），不支持写相对路径 `url("assets/xxx.png")`；而 `iconOverrides`、壁纸、默认封面、卡片九宫格底图放在 `assets/` 目录内并在 JSON 中写**纯文件名**。

### 2.3 源码级渲染优先级（冲突时谁生效）

1. **卡片底图（严格互斥单生效）**：
   `settingsCard.nineSlice`（`isEnabled == true` 且有图） > `settingsCard.backgroundImageFilename`（平铺/填充底纹图） > 纯色液态玻璃（`glassStyle` + `cardTintHex` / `customCSS`）。
2. **卡片角花 / 顶边装饰**：
   `settingsCard.ornamentCSS` > `settingsCard.customCSS` 中的 `.card-ornament` / `.ornament` 规则 > `settingsCard.decorationSVG`。
   > 若同时填写 `ornamentCSS` 与 `decorationSVG`，渲染器以 **`ornamentCSS` 为优先**；使用 `ornamentCSS` 嵌入透明 PNG 或 CSS 装饰时，请将 `decorationSVG` 置为 `null`。
3. **图标底座**：
   `settingsCard.iconBadgeCSS` > `settingsCard.customCSS` 中的 `.icon-badge` / `.card-icon` 规则 > `settingsCard.iconBadgeStyle` 预设枚举。
   > 自定义透明 PNG 贴纸图标（`iconOverrides.*.imageFilename`）始终纯净高清展示，不强套 SF Symbol 底座框。
4. **阅读器排版组件**：
   `chapterTitleCSS` / `commentBubbleCSS` / `godCommentCSS` 非空时优先接管对应渲染；结构化枚举字段（`chapterTitle` / `commentStyle`）作为兜底，且 `chapterTitle.splitChapterNumber`、`chapterTitle.dropCapEnabled`、`commentStyle.bubbleScale/Width/Height/TextSize/TextOffsetX/Y/BaselineOffset` 即使启用 CSS 也会继续生效。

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
| `iconOverrides` | `Map` | 建议填 | **90 个全站交互图标槽位**覆盖字典（精确 Key 见第四章） |
| `chapterTitleCSS` | `String?` | 建议填 | 章节标题 CSS（排版骨架 + 透明 PNG 主题插画或具象主题 SVG） |
| `commentBubbleCSS` | `String?` | 建议填 | 段评气泡 CSS（浅/深双模透明 PNG 主题气泡贴纸或具象异形 SVG） |
| `godCommentCSS` | `String?` | 建议填 | 神评卡片 CSS（玻璃渐变卡片 + 透明 PNG 主题角标或具象 SVG） |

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
| `themeBadgeImageFilename` | `String?` | 文件名或 `null` | `null` | 设置页「外观与主题」左侧 1:1 专属主题徽章封面图（建议 `256×256` PNG/JPG，放 `assets/` 下；留空时自动回退为顶部裁切壁纸 + 居中 `settingsTheme` 图标） |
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

### 3.2 `chrome.settingsCard`（卡片表面、透明贴纸角花与图标底座 CSS）

| 字段 | 类型 | 取值范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `iconBadgeStyle` | `Enum` | `"tintedRounded"` \| `"glassCircle"` \| `"outline"` \| `"plain"` | `"tintedRounded"` | 图标底座兜底样式（无 `iconBadgeCSS` 时生效） |
| **`iconBadgeCSS`** | `String?` | 原生 CSS | `null` | **推荐**：自定义图标底座 CSS（支持 `.icon-badge` / `.card-icon` 或裸声明，支持渐变、描边、圆角、投影、图标 `color` 以及 `background-image: url("data:image/png;base64,...")` 透明徽章底图） |
| **`ornamentCSS`** | `String?` | 原生 CSS | `null` | **推荐**：自定义角花/顶边装饰 CSS（支持 `.card-ornament` / `.ornament` 与 `.dark .card-ornament`，**强烈推荐嵌入透明底 PNG 主题贴纸** `background-image: url("data:image/png;base64,...")` + `background-size: contain; background-repeat: no-repeat;`，角花尺寸上限 `88×88px`，顶边条高度上限 `36px`；纯文本模式则嵌具象主题多层 SVG） |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | `null` | 可选兜底：仅在未填写 `ornamentCSS` 时生效（若设了 `ornamentCSS` 则被覆盖） |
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
| `bubbleWidth` / `bubbleHeight` | `Double` | `0` 或 `12`–`120` / `12`–`96` | `0` | 显式固定宽高 pt（`0` = 自适应；**使用透明贴纸气泡时建议设为贴纸真实长宽比，如 `34×24`**） |
| `bubbleTextSize` | `Double` | `0` 或 `6`–`36` | `0` | 显式气泡字号 pt（`0` = 自动；贴纸气泡建议 `9`–`11`） |
| `bubbleTextOffsetX` / `bubbleTextOffsetY` | `Double` | `-36` – `36` | `0` | 气泡内文字微调偏移 pt（正值向右/向下；**用于把数字精准移到萌宠/异形气泡的留白处**） |
| `bubbleBaselineOffset` | `Double` | `-16` – `16` | `0` | 气泡相对正文基线垂直偏移 pt（正值上移） |
| `minHotCommentCount` | `Int` | `≥ 1` | `1` | 显示热评气泡的最小评论数阈值 |
| `godCommentStyle` | `Enum` | `"accentBar"` \| `"tintedCard"` \| `"classicBox"` | `"accentBar"` | 兜底神评卡片样式 |
| `godCommentMaxLines` | `Int` | `0`（不限）或 `1`–`6` | `0` | 神评卡片最多显示行数（`0` 表示不限行数全文展示，`1`–`6` 截断并加省略号） |
| `godCommentMaxCount` | `Int` | `1` – `5` | `1` | 每段神评最多显示条数（`> 1` 时自动从同段热评补齐并去重） |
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
| **`customCSS`** | `String?` | 原生 CSS | **推荐**：章末热评栏容器样式覆盖（可同时嵌右下角透明 PNG 主题角标） |
| `decorationSVG` | `String?` | 内联 `<svg ...>` | 可选辅助：右上角具象主题矢量角花 |

---

### 3.6 `headerFooter` 与 `typographyPreset`

- **`headerFooter`**（支持全屏自由拖拽画布 + 底部阅读进度条自由自定义）：
  - `layoutMode`：`"classicGrid"` \| `"freeCanvas"`（推荐 `"freeCanvas"` 自由拖拽排版）
  - `headerHeight` / `footerHeight`（`14`–`72`，默认 `28` / `26`，控制顶/底页眉页脚区域高度 pt）
  - `useSeparateFirstPageLayout`（`Bool`，是否开启章节首页独立页眉页脚布局）
  - `freeWidgets` / `firstPageWidgets`（`[ReaderFreeMarginWidget]`，每项含 `kind`、`xRatio` `0`–`1`、`yRatio` `0`–`1`、`anchor` `"leading"|"center"|"trailing"`、可选 `fontSize` `8`–`22`、`opacity` `0.15`–`1.0`、`rotationDegrees` `-180`–`180`、`widthRatio` `0.15`–`1.0`、`customText`、`customDateFormat`；在 `"freeCanvas"` 模式下若省略 `freeWidgets`，导入时会自动按下方经典 6 槽位与进度条生成对应组件）
  - `headerLeft` / `headerCenter` / `headerRight`、`footerLeft` / `footerCenter` / `footerRight`（经典兼容字段）：`"none"` \| `"bookTitle"` \| `"chapterTitle"` \| `"progressPercent"` \| `"pageNumber"` \| `"time"` \| `"battery"` \| `"timeAndBattery"`
  - `fontSize`（`6`–`24`，推荐 `10.5`–`12`）、`opacity`（`0.0`–`1.0`，推荐 `0.42`–`0.58`）、`showHeaderDivider`（`Bool`）、`chromeStyle`（`"minimal"` \| `"glassCapsule"`）
  - **底部阅读进度条自定义字段**：
    - `progressBarStyle`：`"hairline"`（发丝细线） \| `"chapterTicks"`（章节刻度） \| `"glowCapsule"`（柔光胶囊） \| `"hidden"`（隐藏）
    - `progressBarHeight`（`Double`，`1.0`–`8.0` pt，默认 `2.0`）
    - `progressBarCornerRadius`（`Double`，`0.0`–`4.0` pt，默认 `1.0`）
    - `progressBarWidthRatio`（`Double`，`0.2`–`1.0`，默认 `1.0`，控制进度条居中宽度占比）
    - `progressBarFillColorHex`（`String?`，`#RRGGBB`，自定义已读进度填充色，省略则自动跟随主题强调色/墨色）
    - `progressBarTrackColorHex`（`String?`，`#RRGGBB`，自定义进度条背景轨道色，省略则自动淡隐适配）
- **`typographyPreset`（可选）**：
  - `fontFamily`（`"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"`）、`customFontPostScriptName`（`String?`，搭配 `.qtheme` 内 `fonts/*.ttf` 自动注册绑定）、`fontSize`（`12`–`40`，推荐 `18`–`21`）、`lineSpacing`（`0`–`40`，推荐 `9`–`13`）、`paragraphSpacing`（`0`–`60`，推荐 `12`–`18`）、`horizontalMargin` / `leftMargin` / `rightMargin`（`8`–`100`，推荐 `20`–`26`）、`verticalMarginTop` / `verticalMarginBottom`（`0`–`64`，推荐 `12`–`20`）、`letterSpacing`（`-1`–`8`，推荐 `0.2`–`0.6`）、`firstLineIndentEnabled`（`Bool`）、`textAlignment`（`"justified"` \| `"leading"`）

---

## 四、`iconOverrides` 全量 90 个全站图标槽位清单

每个槽位值结构：
```json
{
  "symbolName": "book.closed.fill",
  "imageFilename": "icon_tab_bookshelf.png",
  "selectedImageFilename": "icon_tab_bookshelf_selected.png",
  "darkImageFilename": null,
  "darkSelectedImageFilename": null,
  "useOriginalColors": true
}
```
- **`.qtheme` 透明贴纸主题包（强烈推荐）**：把统一手绘/插画风格的透明底 PNG 放进 `assets/` 并填纯文件名到 `imageFilename`（彩色贴纸必须设 **`"useOriginalColors": true`**，单色剪影随主题强调色才设 `false`）；底部 6 个 Tab 槽位（含新增 `tabAICompanion` 伴读）均支持 **4 态 PNG**（浅未选 / 浅选中 / 深未选 / 深选中），推荐 `128×128px` 或 `256×256px` 且图案占画布 `80%–90%`。
- **纯 JSON / 未画图槽位**：填真实存在的 iOS SF Symbols `symbolName`（严禁编造不存在的符号名如 `compass`/`anchor`/`scroll`，填错会自动回退默认符号），图片字段置 `null` 或省略；**未填写的槽位自动保持默认图标，100% 兼容旧主题包**。

### 全量 100 个精确 Key（按 5 大分组）

> **旧主题包向下兼容兜底（v0.3.16+）**：`settingsCloudSpace` 未填时自动继承 `settingsICloud`，`settingsReadingStats` / `tabJournal` 继承 `bookshelfStats`，`themeOnlineStore` 继承 `themeImportPack`，`themeVibeBundle` 继承 `settingsLaunchAnimation`。新创作主题建议 100 个槽位独立配置。

| 分组 | 精确 Key | 界面位置 | 默认 SF Symbol |
| :--- | :--- | :--- | :--- |
| **1. 底部导航栏（6）** | `tabBookshelf` | 书架（兼听书迷你窗阅读态） | `books.vertical.fill` |
| | `tabDiscover` | 发现 | `safari` |
| | `tabAICompanion` | 伴读（AI 伴读独立 Tab） | `sparkles.rectangle.stack` |
| | `tabJournal` | 手账 | `chart.bar.xaxis` |
| | `tabSettings` | 设置 | `gearshape` |
| | `tabSearch` | 搜索 | `magnifyingglass` |
| **2. 书架·发现·手帐（30）** | `bookshelfImport` | 书架顶部导入菜单按钮 | `plus` |
| | `bookshelfImportFile` | 书架 `+` 菜单 · 从文件导入书籍/主题/书源 | `folder.badge.plus` |
| | `bookshelfWebArticle` | 书架 `+` 菜单 · 收录网页长文 | `globe.badge.chevron.backward` |
| | `bookshelfRadar` | 书架菜单 · 追更雷达 | `dot.radiowaves.left.and.right` |
| | `bookshelfDailyDigest` | 今日追更合刊连读 | `newspaper.fill` |
| | `bookshelfStats` | 书架跳转阅读手账 | `chart.bar.xaxis` |
| | `bookshelfMore` | 书架右上角更多菜单按钮 | `ellipsis` |
| | `bookshelfSearch` | 书架更多菜单 · 搜索书架 | `magnifyingglass` |
| | `bookshelfFullTextSearch` | 书架更多菜单 · 全书库正文与笔记全文检索 | `text.magnifyingglass` |
| | `bookshelfLayoutMode` | 书架更多菜单 · 书架视图 | `books.vertical` |
| | `bookshelfProgressStyle` | 书架更多菜单 · 进度图案 | `moonphase.waxing.crescent` |
| | `bookshelfSortOrder` | 书架更多菜单 · 排序方式 | `arrow.up.arrow.down` |
| | `bookshelfCollections` | 书架更多菜单 · 作品合集与宇宙时间线 | `books.vertical` |
| | `bookshelfBlindBox` | 书架更多菜单 · 书荒盲盒今日抽书 | `sparkles` |
| | `bookshelfHealthCheck` | 书架更多菜单 · 书架一键体检 | `wand.and.stars` |
| | `bookshelfBatchCover` | 书架更多菜单 · 批量补齐封面 | `photo.badge.plus` |
| | `bookshelfFattenGoal` | 书架更多菜单 · 养肥开宰阈值提醒 | `hourglass.badge.plus` |
| | `bookshelfBatchManage` | 书架更多菜单 · 批量整理书籍 | `checklist` |
| | `bookshelfPrivateVault` | 书架更多菜单 · 藏书暗格（私密书架） | `lock.shield` |
| | `discoverFilter` | 发现页分类筛选 | `line.3.horizontal.decrease.circle` |
| | `discoverTasteFilter` | 发现页口味画像与防雷 | `slider.horizontal.3` |
| | `discoverSort` | 发现页聚合书源排序 | `arrow.up.arrow.down` |
| | `discoverManage` | 发现页管理书源 | `slider.horizontal.3` |
| | `discoverBooklistPlaza` | 发现页顶栏 · 书荒广场社区书单 | `text.book.closed` |
| | `companionKnowledgeBrain` | AI 伴读顶栏 · 全库 AI 知识大脑与语义检索 | `brain.head.profile` |
| | `companionAddBook` | AI 伴读顶栏 · 为书架书籍新建 AI 档案 | `plus` |
| | `journalAddWidget` | 手帐添加小组件 | `plus` |
| | `journalEditLayout` | 手帐编辑布局 | `square.grid.2x2` |
| | `journalTools` | 手帐工具箱菜单 | `sparkles.rectangle.stack` |
| | `journalCalendar` | 手帐阅读日历开关 | `calendar` |
| **3. 阅读与听书（23）** | `readerBack` | 阅读页返回 | `chevron.left` |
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
| | `aiMascotAvatar` | 伴读卡通悬浮形象（正文悬浮球与伴读页） | `sparkles` |
| | `readerHighlight` | 正文高亮 | `highlighter` |
| | `readerMore` | 阅读器右上角更多菜单 | `ellipsis` |
| | `readerSplitCompanion` | 双栏/分屏伴读 | `rectangle.split.2x1` |
| | `readerRefresh` | 刷新当前章节 | `arrow.clockwise` |
| | `audioVoiceEngine` | 听书控制台 · 音色引擎 | `person.wave.2` |
| | `audioEnhance` | 听书控制台 · 跳过与增强 | `slider.horizontal.3` |
| | `audioAmbient` | 听书控制台 · 伴读白噪音 | `waveform` |
| | `audioSleepTimer` | 听书控制台 · 睡眠定时 | `moon.zzz` |
| | `audioTOC` | 听书控制台 · 剧集/目录 | `list.bullet` |
| | `audioPodcast` | AI 档案 / 听书 · 双人 AI 播客导读 | `mic.and.signal.meter.fill` |
| | `audioSubtitles` | 短剧 / 听书 · 端侧语音实时字幕 | `captions.bubble` |
| **4. 设置功能入口（27）** | `settingsTheme` | 外观与主题 | `paintpalette` |
| | `settingsSources` | 开源书源 3.0 | `doc.text.magnifyingglass` |
| | `settingsAPI` | 自有后端 API | `server.rack` |
| | `settingsOPDS` | 私有书库 OPDS | `books.vertical.circle` |
| | `settingsTypography` | 默认正文排版与翻页 | `textformat.size` |
| | `settingsEyeCare` | 护眼与墨水屏 | `eye.circle` |
| | `settingsIPadLayout` | iPad 大屏布局与交互 | `ipad.landscape` |
| | `settingsSceneAutomation` | 昼夜自动换肤与布局 | `sun.and.horizon.fill` |
| | `settingsLaunchAnimation` | 启动、加载与白噪音 | `sparkles.tv` |
| | `settingsTTS` | 听书引擎与 AI 语音 | `headphones` |
| | `settingsAI` | AI 伴读助手 | `sparkles` |
| | `settingsReadingStats` | 阅读手账统计（月报/年报/时长） | `chart.bar.xaxis` |
| | `settingsNotes` | 书房摘录本（划线/声文/分镜） | `quote.opening` |
| | `settingsReplace` | 正文净化规则 | `wand.and.stars` |
| | `settingsHighlight` | 正文高亮规则 | `highlighter` |
| | `settingsContextualTypesetting` | 语境排版 | `sparkles.rectangle.stack` |
| | `settingsSmartFormat` | 网文智能排版净化 | `text.alignleft` |
| | `settingsCloudSpace` | 观页云空间跨端同步 | `icloud.and.arrow.up` |
| | `settingsICloud` | iCloud 跨设备同步 | `icloud.fill` |
| | `settingsWebDAV` | WebDAV 增量云备份 | `externaldrive.badge.icloud` |
| | `settingsTimeMachine` | 本地备份与时光机 | `clock.arrow.circlepath` |
| | `settingsWiFi` | 局域网 Wi-Fi 传书 | `wifi` |
| | `settingsDownloads` | 离线下载中心 | `arrow.down.circle` |
| | `settingsChapterCache` | 章节预加载与缓存 | `square.stack.3d.down.right` |
| | `settingsStorage` | 缓存与存储空间 | `internaldrive` |
| | `settingsPrivacy` | 书房隐私锁 | `faceid` |
| | `settingsLogs` | 诊断与运行日志 | `stethoscope` |
| **5. 外观与主题目录（14）** | `themeSwitcher` | 主题切换 | `square.grid.2x2.fill` |
| | `themeOnlineStore` | 在线主题广场（https://themes.huaiju.xyz） | `sparkles.rectangle.stack` |
| | `themeReaderStyle` | 阅读界面 | `book.pages` |
| | `themeTabIcons` | Tab 栏与全站图标 | `app.badge.checkmark` |
| | `themeVibeBundle` | 启动、加载与白噪音氛围套件 | `waveform.and.mic` |
| | `themeBookshelfCover` | 书架与默认封面 | `books.vertical` |
| | `themePageWallpaper` | 页面壁纸与混色光晕 | `photo.on.rectangle.angled` |
| | `themeCardAppearance` | 卡片背景与九宫格（含 Bento 实时预览） | `rectangle.3.group` |
| | `themeGlobalFont` | 全局字体 | `textformat` |
| | `themeAssetLibrary` | 主题素材库 | `photo.stack` |
| | `themePhotoWizard` | 照片一键生成主题 | `wand.and.stars` |
| | `themeImportPack` | 导入主题包 | `square.and.arrow.down` |
| | `themeLiveBridge` | AI 实时主题联调 | `antenna.radiowaves.left.and.right` |
| | `themeAIGuide` | AI 主题创作指南 | `doc.richtext` |

---

## 五、原生 CSS × 透明贴纸 × 具象 SVG 渲染引擎与实战配方库

### 5.1 全部 CSS 字段与可用选择器

| CSS 字段 | 支持的选择器 | 优先级与贴纸说明 |
| :--- | :--- | :--- |
| `chapterTitleCSS` | 裸声明、`.chapter-title`、`.chapter-kicker`（别名 `.kicker`）、`::before` / `::after` | 优先于 `chapterTitle.decoration`；支持 `data:image/png;base64,...` 主题插画 |
| `commentBubbleCSS` | 裸声明、`.comment-bubble`、`::before` / `::after` | 优先于 `commentStyle.bubbleStyle`；支持浅/深双模透明 PNG 异形气泡 |
| `godCommentCSS` | 裸声明、`.god-comment`、`.god-comment-tag`（别名 `.tag`）、`.god-comment-text`（别名 `.text`）、`::before` / `::after` | 优先于 `commentStyle.godCommentStyle`；可叠加角落透明贴纸 |
| `settingsCard.ornamentCSS` | 裸声明、`.card-ornament`、`.ornament`（也兼容素材库 CSS 作用域） | **优先于 `decorationSVG`**；位置跟随 `decorationPosition`，**支持透明 PNG 贴纸**（角花 `8–88pt`，顶边条高 `4–36pt`） |
| `settingsCard.iconBadgeCSS` | 裸声明、`.icon-badge`、`.card-icon`（也兼容素材库 CSS 作用域） | **优先于 `iconBadgeStyle`**；支持渐变/描边或透明 PNG 底座框，`color` 控制符号前景色 |
| `settingsCard.customCSS` | 裸声明、`.card`、`.settings-card`；可选内嵌 `.card-ornament`/`.ornament`、`.icon-badge`/`.card-icon` | 卡片整体盒模型覆盖（圆角限幅 `4`–`32pt`，线宽上限 `3pt`） |
| `bookDetail.customCSS` & `bookDetail.htmlTemplate` | `.bd-page`（`--layout: bento\|centered`、`--intro-lines`、`--toc-preview-count`）、`.bd-hero`/`.bd-metrics`/`.bd-tags`/`.bd-toc`/`.bd-comments`/`.bd-intro`/`.bd-characters`/`.bd-sources`/`.bd-custom-card`（`order`、`display: none`）、`.bd-metric-words\|chapters\|sources\|status`、`.bd-card`、`.bd-rank-badge`、`.dark` | 跟随当前 `ThemePack` 导出分享；`htmlTemplate` 为可选离线无 JS 沙盒卡片（支持 `{{title}}`/`{{author}}`/`{{wordCount}}`/`{{status}}`/`{{chapterCount}}`/`{{latestChapter}}`/`{{sourceName}}`/`{{sourceCount}}`/`{{rankBadge}}`/`{{tagsHtml}}`/`{{intro}}`/`{{coverDataURL}}`），留空则 100% 纯原生渲染 |
| `commentStyle.chapterBar.customCSS` | 裸声明、`.card`、`.settings-card`、`.god-comment` | 章末热评栏外框与角落贴纸覆盖 |
| **通用深色覆盖（全字段）** | `.dark { ... }`、`.dark .xxx { ... }` 或 `@media (prefers-color-scheme: dark) { ... }` | 浅色先应用、深色后覆盖（可在 `.dark` 中替换深色版 PNG 贴纸） |

### 5.2 全部支持的 CSS 属性（严格白名单）

- **颜色与变量**：`var(--accent)`（主强调色）、`var(--ink)`（主墨色）、`var(--ink-secondary)`（次级墨色，**注意不是 `--secondary-ink`**）、`var(--paper)`（纸面/卡片底色）、`currentColor`（映射到主强调色）、`#RGB`/`#RRGGBB`/`rgb()`/`rgba()`/`transparent`。
- **背景与渐变**：`background`、`background-color`、`linear-gradient(角度deg, 色1, 色2, ...)`
- **透明 PNG / WebP 贴纸与具象 SVG 背景**：
  - `background-image: url("data:image/png;base64,...");`（支持 `png` / `webp` / `gif` / `jpeg`，单条上限 `8 MB`）
  - `background-image: url("data:image/svg+xml,<svg ...>...</svg>");`（支持 `;utf8,` 或 `;base64,`，单条上限 `32 KB`）
  - `background-size`（**透明贴纸必写 `contain` 或显式 `Wpx Hpx`**；另支持 `cover` / `auto` / `100% 100%`）、`background-position`（`center` / `top center` / `bottom center` / `right bottom` / `left top` 等）、`background-repeat`（`no-repeat` / `repeat-x` / `repeat-y` / `repeat`）、`svg-cap-insets`（SVG 九宫格拉伸保护边：`上 右 下 左`）
- **文字排版**：`color`、`font-size`（`px`/`pt`/`em`/`%`，范围 `6`–`54pt`）、`font-weight`（`100`–`900` / `normal` / `medium` / `semibold` / `bold`）、`font-style`（`italic` / `normal`）、`font-family`（`serif`/`songti`/`宋体`、`kaiti`/`楷体`、`fangsong`/`仿宋`、`sans-serif`/`heiti`/`pingfang`/`黑体`、`monospace`）、`letter-spacing`、`line-height`、`text-align`（`left`/`center`/`right`）、`opacity`、`vertical-align`（`super`/`sub`/`baseline`）
- **盒模型、边框与阴影**：`border`、`border-top`/`right`/`bottom`/`left`（支持 `solid`/`dashed`/`dotted`/`double`/`none`）、`border-width`、`border-color`、`border-style`、`border-radius`（`999px` 自动胶囊）、`padding`、`margin`、`box-shadow`
- **显式尺寸与微调**：`width`（`10`–`160pt`，角花限幅 `8`–`88pt`）、`min-width`、`height`（`10`–`120pt`，角花顶边限幅 `4`–`36pt`）、`min-height`、`text-offset-x` / `text-offset-y`（`-36`–`36pt`）、`transform`（`scale(0.5~2.5)`、`translate`/`translateX`/`translateY`）
- **伪元素与内容**：`::before` / `::after` 支持 `content: "...";` 与 `color: ...;`

### 5.3 透明贴纸 × CSS 实战配方库（Cookbook — 告别普通线条）

1. **卡片角花透明贴纸（`settingsCard.ornamentCSS` + `decorationPosition: "topTrailing"`）**：
   ```css
   /* 全量主题首选：透明底主题小贴纸（如杯中玉桂狗 / 樱花枝 / 剑气印章） */
   .card-ornament {
     width: 44px;
     height: 44px;
     background-image: url("data:image/png;base64,<浅色透明贴纸PNG>");
     background-size: contain;
     background-position: center;
     background-repeat: no-repeat;
     opacity: 0.92;
   }
   .dark .card-ornament {
     background-image: url("data:image/png;base64,<深色透明贴纸PNG或同图>");
     opacity: 0.88;
   }
   ```
2. **卡片顶边主题贴纸条（`settingsCard.ornamentCSS` + `decorationPosition: "headerStrip"`）**：
   ```css
   /* 顶边手绘蕾丝 / 云朵挂旗 / 山水云带透明 PNG，height 限幅 4–36px */
   .card-ornament {
     height: 24px;
     background-image: url("data:image/png;base64,<宽幅透明顶边装饰PNG>");
     background-size: contain;
     background-position: center;
     background-repeat: no-repeat;
     opacity: 0.90;
   }
   ```
3. **图标底座（`settingsCard.iconBadgeCSS` — 玻璃柔光或透明 PNG 主题底托）**：
   ```css
   /* 方案 A：透明主题底托 PNG（如云朵垫 / 樱花托 / 玉佩底） */
   .icon-badge {
     background-image: url("data:image/png;base64,<透明徽章底座PNG>");
     background-size: contain;
     background-position: center;
     background-repeat: no-repeat;
     color: var(--accent);
   }
   /* 方案 B：主题色液态柔光渐变底座 */
   .icon-badge {
     background: linear-gradient(135deg, rgba(0, 136, 255, 0.18), rgba(147, 213, 255, 0.08));
     border: 1px solid rgba(0, 136, 255, 0.28);
     border-radius: 12px;
     color: var(--accent);
   }
   ```
4. **章节标题主题插画（`chapterTitleCSS` — CSS 排版 × 透明贴纸插画）**：
   ```css
   .chapter-kicker {
     font-size: 12px;
     font-weight: 600;
     letter-spacing: 2.2px;
     color: var(--accent);
     text-align: center;
     margin-bottom: 6px;
   }
   .chapter-title {
     font-family: kaiti;
     font-size: 22px;
     font-weight: 700;
     text-align: center;
     color: var(--ink);
     padding: 4px 12px 118px 12px;
     background-image: url("data:image/png;base64,<章节标题透明主题插画PNG>");
     background-size: 132px 110px;
     background-position: bottom center;
     background-repeat: no-repeat;
   }
   .dark .chapter-kicker { color: var(--accent); }
   .dark .chapter-title { color: var(--ink); }
   ```
5. **浅/深双模透明贴纸段评气泡（`commentBubbleCSS` + `commentStyle` 偏移精调）**：
   ```css
   /* 配合 commentStyle: bubbleWidth: 34, bubbleHeight: 24, bubbleTextSize: 9.5, bubbleTextOffsetY: 1 */
   .comment-bubble {
     color: #1B3A57;
     font-size: 9.5px;
     font-weight: 700;
     background-image: url("data:image/png;base64,<浅色透明异形气泡PNG>");
     background-size: 100% 100%;
     background-repeat: no-repeat;
   }
   .dark .comment-bubble {
     color: #E8F4FF;
     background-image: url("data:image/png;base64,<深色透明异形气泡PNG>");
     background-size: 100% 100%;
     background-repeat: no-repeat;
   }
   ```
6. **神评卡片 / 章末热评栏（`godCommentCSS` — CSS 玻璃卡片 × 右下角主题贴纸）**：
   ```css
   .god-comment {
     background: linear-gradient(135deg, rgba(235, 246, 255, 0.92), rgba(255, 255, 255, 0.96));
     border: 0.8px solid rgba(0, 136, 255, 0.22);
     border-radius: 18px;
     padding: 12px 54px 12px 14px;
     background-image: url("data:image/png;base64,<右下角透明小挂件贴纸PNG>");
     background-size: 42px 42px;
     background-position: right bottom;
     background-repeat: no-repeat;
   }
   .god-comment-tag { color: #FFFFFF; background-color: var(--accent); border-radius: 6px; padding: 1px 6px; font-size: 11px; font-weight: 700; }
   .god-comment-text { color: var(--ink); font-size: 13.5px; line-height: 1.55; }
   .dark .god-comment {
     background: linear-gradient(135deg, rgba(22, 41, 64, 0.92), rgba(15, 29, 46, 0.94));
     border: 0.8px solid rgba(92, 206, 255, 0.24);
   }
   ```
7. **纯文本 JSON 模式兜底（无生图能力时）：具象主题多层彩色 SVG 示例（严禁简单折角线）**：
   ```css
   /* 云朵星星具象角标 SVG（示例：多路径+双色填色+暖描边，而非普通两条直线） */
   .card-ornament {
     width: 48px;
     height: 32px;
     background-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 42'><path d='M16 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 25 10a10 10 0 0 0-9 23Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/><path d='M48 8l2 4 4 2-4 2-2 4-2-4-4-2 4-2Z' fill='%23FFD966'/><circle cx='14' cy='12' r='2.5' fill='%2393D5FF'/></svg>");
     background-size: contain;
     background-position: center;
     background-repeat: no-repeat;
   }
   ```

### 5.4 SVG 安全边界（使用辅助 SVG 时必须遵守）

- 单条 SVG `≤ 32 KB`（推荐 `1.5–12 KB`），必须包含明确 `viewBox="0 0 W H"`；
- 严禁 `<script`、`<foreignObject`、`javascript:` 与外网 `http://` / `https://` URL（仅允许标准 `xmlns="http://www.w3.org/2000/svg"` 与 `xlink` 命名空间）；
- 需随主题变色的元素使用 `var(--accent)` / `var(--ink)` / `var(--ink-secondary)` / `var(--paper)`，具象彩色插画可用低饱和暖描边配主题色块。

---

## 六、配套动效、白噪音与主题手帐小组件规范

### 6.1 启幕启动动画 `splash/*.guanyesplash`（透明主视觉 × CSS 动效）

- 支持 `kind`: `"htmlBundle"`（推荐，≤ `256 KB`）、`"animatedImage"`（透明 GIF/APNG/WebP，≤ `12 MB`）、`"video"`（MP4/MOV，≤ `25 MB`）。
- 离线沙箱 CSP：`default-src 'none'; connect-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:` — **原生允许 `<img src="data:image/png;base64,...">`**！
- 注入变量：`--accent`、`--bg`、`--ink`、`--ink-secondary`；占位符：`{{accent}}`、`{{bg}}`、`{{ink}}`、`{{inkSecondary}}`、`{{appName}}`；`suggestedDuration` 推荐 `1.8`–`2.4`。
- **推荐结构（透明底主题吉祥物跃出 + CSS 氛围动效，拒绝纯线条淡入）**：

```json
{
  "schemaVersion": 1,
  "name": "晴空杯偶启幕",
  "author": "AI 主题工坊",
  "tagline": "星光轻浮，主题吉祥物跃出开启阅读",
  "kind": "htmlBundle",
  "suggestedDuration": 2.2,
  "htmlContent": "<style>html,body{margin:0;width:100%;height:100%;overflow:hidden;background:var(--bg);color:var(--ink);display:flex;align-items:center;justify-content:center;font-family:-apple-system,\"PingFang SC\",sans-serif}.glow{position:absolute;inset:0;background:radial-gradient(circle at 50% 44%,color-mix(in srgb,var(--accent) 20%,transparent),transparent 62%)}.stage{position:relative;z-index:2;text-align:center;animation:popIn .85s cubic-bezier(.22,1,.36,1) both}.mascot{width:168px;height:168px;object-fit:contain;filter:drop-shadow(0 12px 22px rgba(0,0,0,.12));animation:bob 2.2s ease-in-out infinite}.title{font-size:24px;font-weight:700;letter-spacing:.16em;margin-top:12px}.sub{font-size:12px;color:var(--ink-secondary);margin-top:6px}@keyframes popIn{from{opacity:0;transform:translateY(22px) scale(.86)}to{opacity:1;transform:none}}@keyframes bob{0%,100%{transform:translateY(0)}50%{transform:translateY(-8px)}}</style><div class=\"glow\"></div><div class=\"stage\"><img class=\"mascot\" src=\"data:image/png;base64,<透明主题主视觉PNG>\" alt=\"\"/><div class=\"title\">{{appName}}</div><div class=\"sub\">云端书房 · 静候翻页</div></div>"
}
```

### 6.2 章节加载动画 `loader/*.guanyeloader`（首选透明贴纸 `customSticker` 或透明动图）

**强烈推荐用 `kind: "customSticker"` 直接把透明底主题贴纸变成弹跳/呼吸/旋转加载器**（零 HTML 体积焦虑，上限 `8 MB`！），或用 `kind: "animatedImage"` 打包多帧透明 GIF/APNG/WebP（上限 `8 MB`）；仅纯文本兜底时才用 `kind: "htmlBundle"`（≤ `128 KB`，需配具象主题 SVG，禁止空白转圈）：

```json
{
  "schemaVersion": 1,
  "name": "杯中萌宠轻跳加载",
  "author": "AI 主题工坊",
  "kind": "customSticker",
  "stickerMotion": "bounce",
  "mediaExtension": "png",
  "mediaBase64": "<透明底160x160主题贴纸PNG的Base64>"
}
```
- `stickerMotion` 可选值：`"bounce"`（轻盈弹跳，最适合萌宠/角色）｜`"pulse"`（呼吸缩放，最适合印章/花朵/徽章）｜`"spin"`（顺时针旋转，最适合罗盘/船舵/星轮）。

### 6.3 配套伴读白噪音（`bundle.json` / `ambient/`）

- 推荐通过 `bundle.json` 绑定零体积内置离线环境音（用户切换主题时自动切换音源，不强行打开已关闭的总开关）：
  ```json
  { "formatVersion": 2, "builtInSplashID": null, "builtInLoaderID": null, "builtInAmbientID": "builtin.ambient.nightRain" }
  ```
  可用 ID：`"builtin.ambient.nightRain"`（听雨书斋）｜`"builtin.ambient.fireplace"`（松木炉火）｜`"builtin.ambient.oceanWave"`（远洋海浪）｜`"builtin.ambient.breezeLeaves"`（竹林清风）。
- 或在 `.qtheme` 的 `ambient/` 放入 1 条循环音频（`mp3`/`m4a`/`wav`/`aac`/`caf`/`aiff`，≤ `20 MB`）。

### 6.4 严禁在主题包中包含手帐小组件

> **重要红线**：`.qtheme` 主题包**禁止包含** `widgets/*.guanyewidget.json` 目录或文件。客户端导入主题包时已主动忽略 `widgets/` 目录，不会再自动向「阅读手帐」添加小组件，避免用户每次导入新主题都弄乱手帐排版。如需制作独立手帐小组件，请在用户明确要求时单独输出 `.guanyewidget.json` 文件，不要打包进 `.qtheme`。

### 6.5 独立书籍详情页模板（`.guanyedetail.json` / AI 一键粘贴批量入库）

除写入 `theme.json` 的 `bookDetail` 字段外，也可单独生成 **1 套或多套** 书籍详情页模板 JSON，直接在「自定义书籍详情页 → 详情页模板库 → **粘贴 JSON**」或通过系统文件/微信分享 `.guanyedetail.json` 一次性导入并点选生效：

```json
[
  {
    "format": "guanye.bookDetailTemplate.v1",
    "name": "松墨藏书票",
    "tagline": "东方宣纸 · 朱砂篆印",
    "config": {
      "layoutStyle": "centered",
      "introLineLimit": 4,
      "tocPreviewCount": 3,
      "htmlHeight": 268,
      "customCSS": ".bd-page { --layout: centered; --html-height: 268px; } .bd-hero { display: none; } .bd-custom-card { order: 1; } .bd-metrics { order: 2; } .dark .bd-card { border: 1px solid rgba(255,255,255,0.16); }",
      "htmlTemplate": "<div class=\"poster\">...</div>"
    }
  }
]
```

> **编码避坑**：`customCSS` 同时服务原生布局解析器与离线 HTML 卡片，深色样式统一写扁平选择器 `.dark .xxx { ... }`（**不要**在 `customCSS` 中使用嵌套 `@media` / `@keyframes` 大括号块）；`htmlTemplate` 严禁 `<script>` 与外链，空封面用 `img[src=""] { display: none; }` 兜底。

---

## 七、`.qtheme` 一体包结构、自动化打包清单与排错自检

### 7.1 `.qtheme` 一体包目录（标准 ZIP，≤ 128 文件、解压 ≤ 80 MB、禁 `../`）

```text
我的主题.qtheme
├── theme.json                 # 必填：Schema v5 主清单（含内嵌透明贴纸 CSS）
├── assets/                    # 推荐：双模壁纸、九宫格卡片图、默认封面池、透明底 PNG 图标集
├── splash/                    # 推荐：.guanyesplash（含透明主视觉） / .mp4 / .gif / .html
├── loader/                    # 推荐：.guanyeloader（customSticker 透明贴纸 / animatedImage 动图）
├── ambient/                   # 可选：伴读白噪音音频（≤ 20 MB）
├── fonts/                     # 可选：.ttf / .otf / .ttc（≤ 8 个，单文件 ≤ 25 MB）
└── bundle.json                # 可选：内置动效/内置白噪音绑定元数据
```
> 注意：**不要**在 `.qtheme` 中包含 `widgets/` 目录（手帐小组件不再随主题打包/自动安装）。

- **素材库自动归类**：导入后所有壁纸、底纹、透明图标、SVG 与 CSS（含 `ornamentCSS` / `iconBadgeCSS`）均自动按主题名归档到「外观与主题 → 主题素材库」独立折叠组。
- **自带字体与导入预览行为（v0.3.1+）**：
  - 切换主题**不会覆盖**用户已选定的阅读正文字体；「外观与主题 → 全局字体」与阅读器正文字体完全独立。
  - `.qtheme` 中打包进 `fonts/*.ttf/.otf/.ttc` 的字体会在导入预览弹窗中自动展示「主题自带字体」卡片，用户可直接勾选设为**阅读字体**和/或**全局字体**，也可选择「**仅导入**」（只入库不切换当前主题）或「**导入并应用**」。
- **4 种导入入口**（另支持「外观与主题 → AI 实时主题联调」通过局域网 MCP 热更新）：① **系统「文件」App / 微信 / QQ 直接共享至「观页」**（自动按内容与魔数识别 `.qtheme` / `.qthemeset` / `.red` / `.qitheme` / `.qipreset` / `.styles` / `.css` / `.svg` / `.guanyesplash` / `.guanyeloader` / `.guanyewidget` / `.json` / `.zip` / 电子书 / 书源，并在页面顶部弹出液态玻璃识别结果横幅）；②「外观与主题 → 导入主题包」选文件导入；③「外观与主题 → 右上角菜单 → 粘贴主题口令 / AI JSON」（自动剥离 Markdown 代码围栏）；④ 局域网 Wi-Fi 传书。

### 7.2 AI 打包透明 PNG 贴纸的推荐脚本步骤

具备脚本执行能力的 AI 在生图后，建议统一执行 3 步质检再封装进 `.qtheme`：
1. **抠图与透明验证**：确认所有贴纸为 `RGBA` 模式、四角像素 Alpha = `0`、裁去多余透明边并统一留 `8%` 内边距居中到目标画布。
2. **分级压缩**：
   - 存入 `assets/` 的图标压至 `192×192` 或 `256×256`（PNG 量化 / `optimize=True`）；
   - 嵌入 CSS / HTML 的贴纸压至 `96–220px`（`10–45 KB`），再转为单行 Base64 拼进 `data:image/png;base64,...`。
3. **JSON 与体积验收**：用 `json.loads` 验证 `theme.json`、`bundle.json`、`.guanyesplash`、`.guanyeloader` 全部合法，确认 `htmlBundle` ≤ `256 KB`（加载动画 ≤ `128 KB`）、不含 `widgets/` 目录、ZIP 无绝对路径或 `../`。

### 7.3 输出前自检与常见排错表

| 检查项 / 常见踩坑 | 正确做法 |
| :--- | :--- |
| 生成出的角花/段评/动效只是普通线条 | **违背视觉铁律**：全量 `.qtheme` 必须用透明底 PNG 主题贴纸；纯 JSON 必须用具象多层彩色 SVG |
| 透明 PNG 贴纸带白底或灰白假棋盘格 | 必须用真 Alpha 通道抠图并校验四角 Alpha = 0 |
| 透明角花/章节插画贴纸被拉扁变形 | 引擎默认 `background-size` 为 `100% 100%`，务必显式写 **`background-size: contain; background-repeat: no-repeat;`** 或写清等比 `Wpx Hpx` |
| 段评气泡数字压在贴纸图案上看不清 | 给异形贴纸预留数字留白区，并调整 `commentStyle.bubbleWidth` / `bubbleHeight` / `bubbleTextSize` / `bubbleTextOffsetX` / `bubbleTextOffsetY` |
| CSS 里写了 `url("assets/sticker.png")` 不显示 | CSS/HTML/小组件内嵌图片必须用 **`data:image/png;base64,...`**（或 `data:image/svg+xml,...`），只有 JSON 文件名字段才引用 `assets/` |
| 次级文字 CSS 变量写错成 `--secondary-ink` | 必须写 **`var(--ink-secondary)`** |
| 同时写了 `ornamentCSS` 和 `decorationSVG` 看不到 SVG | `ornamentCSS` 优先级高于 `decorationSVG`；二选一即可 |
| 深色模式白底黑字 / 对比度发灰 | 必须写全 `dark*Hex`、`readerPaper.linkPaperColors: true` 及 CSS `.dark { ... }` |
| 压缩包报「不安全的路径结构」 | 禁止绝对路径、符号链接或 `../`，资源放同级 `assets/` 且 JSON 内只写纯文件名 |

---

## 八、完整参考模板（Schema v5 · 主题具象装饰全量示例）

> 以下 `theme.json` 为 100% 合法可直接粘贴导入的 Schema v5 示例（示范**云朵晴空主题**如何用 CSS 骨架搭配具象云朵星芒角花、云朵异形段评气泡、晴空章节标题插画与 100 全槽位；在制作全量 `.qtheme` 压缩包时，将下例 CSS 中的 `data:image/svg+xml,...` 替换为压缩后的**透明底主题 PNG** `data:image/png;base64,...`，并将 `iconOverrides.*.imageFilename` 指向 `assets/icon_*.png` 且设 `"useOriginalColors": true` 即可）：

```json
{
  "id": "8F3C2E10-4A7B-4D1E-9F2A-112233445566",
  "version": 5,
  "name": "晴空云朵茶杯",
  "tagline": "奶油天蓝水彩、透明萌宠贴纸与云朵液态玻璃",
  "isBuiltIn": false,
  "baseSkin": "pureGlass",
  "surfaceTokens": {
    "canvasTint": { "light": "#F2F8FF", "dark": "#0D1726" },
    "glassTint": { "light": "#2B8AE8", "dark": "#6CC0FF" },
    "cardSurface": { "light": "#FFFFFF", "dark": "#15243A" },
    "cardBorder": { "light": "#CFE4FA", "dark": "#264060" },
    "specularHighlightEnabled": true,
    "specularRimIntensity": 0.30
  },
  "chrome": {
    "accentHex": "#2B8AE8",
    "darkAccentHex": "#6CC0FF",
    "canvasTintHex": "#F2F8FF",
    "darkCanvasTintHex": "#0D1726",
    "cardSurfaceHex": "#FFFFFF",
    "darkCardSurfaceHex": "#15243A",
    "inkPrimaryHex": "#1B334D",
    "darkInkPrimaryHex": "#E4F1FD",
    "cardBorderHex": "#CFE4FA",
    "darkCardBorderHex": "#264060",
    "canvasGlowIntensity": 0.45,
    "backgroundImageFilename": null,
    "darkBackgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundOverlayOpacity": 0.65,
    "cardCornerRadius": 22,
    "cardOpacity": 0.95,
    "glassStyle": "regular",
    "glassTintHex": "#2B8AE8",
    "darkGlassTintHex": "#6CC0FF",
    "glassTintOpacity": 0.10,
    "titleFontStyle": "rounded",
    "listDensity": "standard",
    "settingsCard": {
      "iconBadgeStyle": "glassCircle",
      "iconBadgeCSS": ".icon-badge { background: linear-gradient(135deg, rgba(43, 138, 232, 0.16), rgba(147, 213, 255, 0.08)); border: 1px solid rgba(43, 138, 232, 0.28); border-radius: 12px; color: var(--accent); }\n.dark .icon-badge { background: linear-gradient(135deg, rgba(108, 192, 255, 0.22), rgba(108, 192, 255, 0.07)); border: 1px solid rgba(108, 192, 255, 0.32); color: var(--accent); }",
      "ornamentCSS": ".card-ornament { width: 46px; height: 32px; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 42'><path d='M16 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 25 10a10 10 0 0 0-9 23Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/><path d='M48 8l2 4 4 2-4 2-2 4-2-4-4-2 4-2Z' fill='%23FFD966'/><circle cx='13' cy='12' r='2.5' fill='%2393D5FF'/></svg>\"); background-size: contain; background-position: center; background-repeat: no-repeat; opacity: 0.92; }\n.dark .card-ornament { background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 64 42'><path d='M16 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 25 10a10 10 0 0 0-9 23Z' fill='%23233C5C' stroke='%2393D5FF' stroke-width='2.2' stroke-linejoin='round'/><path d='M48 8l2 4 4 2-4 2-2 4-2-4-4-2 4-2Z' fill='%23FFE27A'/><circle cx='13' cy='12' r='2.5' fill='%236CC0FF'/></svg>\"); }",
      "decorationSVG": null,
      "decorationPosition": "topTrailing",
      "titleColorHex": null,
      "subtitleColorHex": null,
      "cardTintHex": null,
      "cardOpacity": 0.96,
      "borderColorHex": null,
      "borderWidth": 0.8,
      "backgroundImageFilename": null,
      "backgroundImageOpacity": 0.20,
      "customCSS": ".card { border-radius: 22px; border: 0.8px solid rgba(43, 138, 232, 0.20); background: linear-gradient(145deg, rgba(255, 255, 255, 0.96), rgba(235, 246, 255, 0.90)); }\n.dark .card { border: 0.8px solid rgba(108, 192, 255, 0.24); background: linear-gradient(145deg, rgba(22, 39, 62, 0.94), rgba(14, 26, 44, 0.90)); }"
    }
  },
  "readerPaper": {
    "backgroundImageFilename": null,
    "darkBackgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundTileMode": false,
    "backgroundOverlayOpacity": 0.65,
    "texture": "xuanPaper",
    "textureIntensity": 0.18,
    "linkPaperColors": true,
    "lightBackgroundHex": "#F5FAFF",
    "lightTextHex": "#1B334D",
    "darkBackgroundHex": "#0E1826",
    "darkTextHex": "#D9EAF8",
    "dialogueColorHex": "#2B8AE8",
    "ttsHighlightStyle": "tintPill",
    "ttsHighlightHex": "#2B8AE8"
  },
  "chapterTitle": {
    "alignment": "center",
    "sizeDelta": 6,
    "colorHex": null,
    "decoration": "none",
    "topSpacing": 12,
    "bottomSpacing": 20,
    "splitChapterNumber": true,
    "fontFamily": "kaiti",
    "isBold": true,
    "dropCapEnabled": false
  },
  "commentStyle": {
    "bubbleStyle": "capsule",
    "bubbleFillHex": null,
    "bubbleTextHex": null,
    "bubbleBorderHex": null,
    "bubbleCornerRadius": 10,
    "bubbleFontScale": 0.70,
    "bubbleOpacity": 0.98,
    "bubbleShowIcon": false,
    "bubbleScale": 1.0,
    "bubbleWidth": 34,
    "bubbleHeight": 24,
    "bubbleTextSize": 10,
    "bubbleTextOffsetX": 0,
    "bubbleTextOffsetY": 1,
    "bubbleBaselineOffset": 0,
    "minHotCommentCount": 1,
    "godCommentStyle": "tintedCard",
    "godCommentMaxLines": 3,
    "godCommentMaxCount": 1,
    "chapterBar": {
      "isEnabled": true,
      "style": "liquidGlass",
      "previewCount": 3,
      "cornerRadius": 20,
      "fillOpacity": 0.66,
      "fillColorHex": null,
      "borderColorHex": null,
      "borderWidth": 0.8,
      "accentColorHex": null,
      "textColorHex": null,
      "showAuthorAndLikes": true,
      "headerTitle": "云端本章说",
      "decorationSVG": null,
      "customCSS": ".card { border: 0.8px solid rgba(43, 138, 232, 0.24); border-radius: 20px; }\n.dark .card { border: 0.8px solid rgba(108, 192, 255, 0.26); }"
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
    "opacity": 0.48,
    "showHeaderDivider": false,
    "chromeStyle": "glassCapsule",
    "layoutMode": "freeCanvas",
    "freeWidgets": [
      { "kind": "chapterTitle", "xRatio": 0.0, "yRatio": 0.0, "anchor": "leading" },
      { "kind": "progressPercent", "xRatio": 1.0, "yRatio": 0.0, "anchor": "trailing" },
      { "kind": "pageNumber", "xRatio": 0.0, "yRatio": 0.985, "anchor": "leading" },
      { "kind": "timeAndBattery", "xRatio": 1.0, "yRatio": 0.985, "anchor": "trailing" },
      { "kind": "progressBar", "xRatio": 0.5, "yRatio": 1.0, "anchor": "center", "widthRatio": 0.85 }
    ],
    "headerHeight": 28,
    "footerHeight": 26,
    "progressBarStyle": "glowCapsule",
    "progressBarHeight": 3.5,
    "progressBarCornerRadius": 2.0,
    "progressBarWidthRatio": 0.85,
    "progressBarFillColorHex": "#2B8AE8",
    "progressBarTrackColorHex": "#CFE4FA"
  },
  "typographyPreset": {
    "fontFamily": "pingfang",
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
  "chapterTitleCSS": ".chapter-kicker { font-size: 12px; font-weight: 600; letter-spacing: 2.2px; color: var(--accent); text-align: center; margin-bottom: 6px; }\n.chapter-title { font-family: kaiti; font-size: 23px; font-weight: 700; text-align: center; color: var(--ink); padding: 6px 14px 44px 14px; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 180 40'><path d='M24 24h36M120 24h36' stroke='%2393D5FF' stroke-width='1.8' stroke-linecap='round'/><path d='M72 30h36a8 8 0 0 0 1-15.8A11 11 0 0 0 88 8a9 9 0 0 0-16 22Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2' stroke-linejoin='round'/><path d='M90 15l1.8 3.6 3.8 1.6-3.8 1.6-1.8 3.6-1.8-3.6-3.8-1.6 3.8-1.6Z' fill='%23FFD966'/></svg>\"); background-size: 168px 36px; background-position: bottom center; background-repeat: no-repeat; }",
  "commentBubbleCSS": ".comment-bubble { color: #1B3A57; font-size: 10px; font-weight: 700; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 56 40'><path d='M12 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 21 10a10 10 0 0 0-9 23Z' fill='%23EBF6FF' stroke='%236B5648' stroke-width='2.4' stroke-linejoin='round'/><circle cx='47' cy='8' r='2.6' fill='%23FFD966'/></svg>\"); background-size: 100% 100%; background-repeat: no-repeat; }\n.dark .comment-bubble { color: #E8F4FF; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 56 40'><path d='M12 33h32a10 10 0 0 0 2-19.8A13 13 0 0 0 21 10a10 10 0 0 0-9 23Z' fill='%23203A59' stroke='%236CC0FF' stroke-width='2.2' stroke-linejoin='round'/><circle cx='47' cy='8' r='2.6' fill='%23FFE27A'/></svg>\"); }",
  "godCommentCSS": ".god-comment { background: linear-gradient(135deg, rgba(235, 246, 255, 0.94), rgba(255, 255, 255, 0.96)); border: 0.8px solid rgba(43, 138, 232, 0.24); border-radius: 18px; padding: 12px 46px 12px 14px; background-image: url(\"data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 44 44'><path d='M22 6l4 9 9 4-9 4-4 9-4-9-9-4 9-4Z' fill='%23FFD966' stroke='%236B5648' stroke-width='1.8' stroke-linejoin='round'/><circle cx='35' cy='11' r='3' fill='%2393D5FF'/></svg>\"); background-size: 32px 32px; background-position: right bottom; background-repeat: no-repeat; }\n.god-comment-tag { color: #FFFFFF; background-color: var(--accent); border-radius: 6px; padding: 1px 6px; font-size: 11px; font-weight: 700; }\n.god-comment-text { color: var(--ink); font-size: 13.5px; line-height: 1.55; }\n.dark .god-comment { background: linear-gradient(135deg, rgba(22, 41, 64, 0.94), rgba(15, 29, 46, 0.95)); border: 0.8px solid rgba(108, 192, 255, 0.26); }",
  "iconOverrides": {
    "tabBookshelf": { "symbolName": "book.closed.fill", "imageFilename": null, "useOriginalColors": false },
    "tabDiscover": { "symbolName": "safari.fill", "imageFilename": null, "useOriginalColors": false },
    "tabAICompanion": { "symbolName": "sparkles.rectangle.stack", "imageFilename": null, "useOriginalColors": false },
    "tabJournal": { "symbolName": "chart.bar.xaxis", "imageFilename": null, "useOriginalColors": false },
    "tabSettings": { "symbolName": "gearshape.fill", "imageFilename": null, "useOriginalColors": false },
    "tabSearch": { "symbolName": "magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "bookshelfImport": { "symbolName": "plus.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "bookshelfImportFile": { "symbolName": "folder.badge.plus", "imageFilename": null, "useOriginalColors": false },
    "bookshelfWebArticle": { "symbolName": "globe.badge.chevron.backward", "imageFilename": null, "useOriginalColors": false },
    "bookshelfRadar": { "symbolName": "dot.radiowaves.left.and.right", "imageFilename": null, "useOriginalColors": false },
    "bookshelfDailyDigest": { "symbolName": "newspaper.fill", "imageFilename": null, "useOriginalColors": false },
    "bookshelfStats": { "symbolName": "chart.bar.xaxis", "imageFilename": null, "useOriginalColors": false },
    "bookshelfMore": { "symbolName": "ellipsis.circle", "imageFilename": null, "useOriginalColors": false },
    "bookshelfSearch": { "symbolName": "magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "bookshelfFullTextSearch": { "symbolName": "text.magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "bookshelfLayoutMode": { "symbolName": "books.vertical", "imageFilename": null, "useOriginalColors": false },
    "bookshelfProgressStyle": { "symbolName": "moonphase.waxing.crescent", "imageFilename": null, "useOriginalColors": false },
    "bookshelfSortOrder": { "symbolName": "arrow.up.arrow.down", "imageFilename": null, "useOriginalColors": false },
    "bookshelfCollections": { "symbolName": "books.vertical", "imageFilename": null, "useOriginalColors": false },
    "bookshelfBlindBox": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "bookshelfHealthCheck": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "bookshelfBatchCover": { "symbolName": "photo.badge.plus", "imageFilename": null, "useOriginalColors": false },
    "bookshelfFattenGoal": { "symbolName": "hourglass.badge.plus", "imageFilename": null, "useOriginalColors": false },
    "bookshelfBatchManage": { "symbolName": "checklist", "imageFilename": null, "useOriginalColors": false },
    "bookshelfPrivateVault": { "symbolName": "lock.shield", "imageFilename": null, "useOriginalColors": false },
    "discoverFilter": { "symbolName": "line.3.horizontal.decrease.circle", "imageFilename": null, "useOriginalColors": false },
    "discoverTasteFilter": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "discoverSort": { "symbolName": "arrow.up.arrow.down", "imageFilename": null, "useOriginalColors": false },
    "discoverManage": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "discoverBooklistPlaza": { "symbolName": "text.book.closed", "imageFilename": null, "useOriginalColors": false },
    "companionKnowledgeBrain": { "symbolName": "brain.head.profile", "imageFilename": null, "useOriginalColors": false },
    "companionAddBook": { "symbolName": "plus", "imageFilename": null, "useOriginalColors": false },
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
    "aiMascotAvatar": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "readerHighlight": { "symbolName": "highlighter", "imageFilename": null, "useOriginalColors": false },
    "readerMore": { "symbolName": "ellipsis.circle", "imageFilename": null, "useOriginalColors": false },
    "readerSplitCompanion": { "symbolName": "rectangle.split.2x1", "imageFilename": null, "useOriginalColors": false },
    "readerRefresh": { "symbolName": "arrow.clockwise", "imageFilename": null, "useOriginalColors": false },
    "audioVoiceEngine": { "symbolName": "person.wave.2", "imageFilename": null, "useOriginalColors": false },
    "audioEnhance": { "symbolName": "slider.horizontal.3", "imageFilename": null, "useOriginalColors": false },
    "audioAmbient": { "symbolName": "waveform", "imageFilename": null, "useOriginalColors": false },
    "audioSleepTimer": { "symbolName": "moon.zzz", "imageFilename": null, "useOriginalColors": false },
    "audioTOC": { "symbolName": "list.bullet", "imageFilename": null, "useOriginalColors": false },
    "audioPodcast": { "symbolName": "mic.and.signal.meter.fill", "imageFilename": null, "useOriginalColors": false },
    "audioSubtitles": { "symbolName": "captions.bubble", "imageFilename": null, "useOriginalColors": false },
    "settingsTheme": { "symbolName": "paintpalette.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsSources": { "symbolName": "doc.text.magnifyingglass", "imageFilename": null, "useOriginalColors": false },
    "settingsAPI": { "symbolName": "server.rack", "imageFilename": null, "useOriginalColors": false },
    "settingsOPDS": { "symbolName": "books.vertical.circle", "imageFilename": null, "useOriginalColors": false },
    "settingsTypography": { "symbolName": "character.book.closed.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsEyeCare": { "symbolName": "eye.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsIPadLayout": { "symbolName": "ipad.landscape", "imageFilename": null, "useOriginalColors": false },
    "settingsSceneAutomation": { "symbolName": "sun.and.horizon.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsLaunchAnimation": { "symbolName": "sparkles.tv", "imageFilename": null, "useOriginalColors": false },
    "settingsTTS": { "symbolName": "headphones.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsAI": { "symbolName": "sparkles", "imageFilename": null, "useOriginalColors": false },
    "settingsReadingStats": { "symbolName": "chart.bar.xaxis", "imageFilename": null, "useOriginalColors": false },
    "settingsNotes": { "symbolName": "quote.opening", "imageFilename": null, "useOriginalColors": false },
    "settingsReplace": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "settingsHighlight": { "symbolName": "highlighter", "imageFilename": null, "useOriginalColors": false },
    "settingsContextualTypesetting": { "symbolName": "sparkles.rectangle.stack", "imageFilename": null, "useOriginalColors": false },
    "settingsSmartFormat": { "symbolName": "text.alignleft", "imageFilename": null, "useOriginalColors": false },
    "settingsCloudSpace": { "symbolName": "icloud.and.arrow.up", "imageFilename": null, "useOriginalColors": false },
    "settingsICloud": { "symbolName": "icloud.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsWebDAV": { "symbolName": "externaldrive.badge.icloud", "imageFilename": null, "useOriginalColors": false },
    "settingsTimeMachine": { "symbolName": "clock.arrow.circlepath", "imageFilename": null, "useOriginalColors": false },
    "settingsWiFi": { "symbolName": "wifi", "imageFilename": null, "useOriginalColors": false },
    "settingsDownloads": { "symbolName": "arrow.down.circle.fill", "imageFilename": null, "useOriginalColors": false },
    "settingsChapterCache": { "symbolName": "square.stack.3d.down.right", "imageFilename": null, "useOriginalColors": false },
    "settingsStorage": { "symbolName": "internaldrive", "imageFilename": null, "useOriginalColors": false },
    "settingsPrivacy": { "symbolName": "faceid", "imageFilename": null, "useOriginalColors": false },
    "settingsLogs": { "symbolName": "stethoscope", "imageFilename": null, "useOriginalColors": false },
    "themeSwitcher": { "symbolName": "square.grid.2x2.fill", "imageFilename": null, "useOriginalColors": false },
    "themeOnlineStore": { "symbolName": "sparkles.rectangle.stack", "imageFilename": null, "useOriginalColors": false },
    "themeReaderStyle": { "symbolName": "book.pages", "imageFilename": null, "useOriginalColors": false },
    "themeTabIcons": { "symbolName": "app.badge.checkmark", "imageFilename": null, "useOriginalColors": false },
    "themeVibeBundle": { "symbolName": "waveform.and.mic", "imageFilename": null, "useOriginalColors": false },
    "themeBookshelfCover": { "symbolName": "books.vertical", "imageFilename": null, "useOriginalColors": false },
    "themePageWallpaper": { "symbolName": "photo.on.rectangle.angled", "imageFilename": null, "useOriginalColors": false },
    "themeCardAppearance": { "symbolName": "rectangle.3.group", "imageFilename": null, "useOriginalColors": false },
    "themeGlobalFont": { "symbolName": "textformat", "imageFilename": null, "useOriginalColors": false },
    "themeAssetLibrary": { "symbolName": "photo.stack", "imageFilename": null, "useOriginalColors": false },
    "themePhotoWizard": { "symbolName": "wand.and.stars", "imageFilename": null, "useOriginalColors": false },
    "themeImportPack": { "symbolName": "square.and.arrow.down", "imageFilename": null, "useOriginalColors": false },
    "themeLiveBridge": { "symbolName": "antenna.radiowaves.left.and.right", "imageFilename": null, "useOriginalColors": false },
    "themeAIGuide": { "symbolName": "doc.richtext", "imageFilename": null, "useOriginalColors": false }
  }
}
```
