# 「观页」全局主题编辑与转换规范（历史归档 · Schema v2）

> [!IMPORTANT]
> 本文档为旧版 Schema v2 归档参考。当前 **观页 v0.2.0+** 请直接阅读最新版全量指南：[AI_THEME_PROMPT_GUIDE.md](./AI_THEME_PROMPT_GUIDE.md)（Schema v5，采用 **CSS 骨架 × 透明底 PNG 主题贴纸 × 具象 SVG 兜底** 规范，严禁普通线条敷衍，含 **68 个全站图标槽位**、角花与图标底座透明贴纸 CSS、段评贴纸气泡、手帐吉祥物小组件、贴纸加载与启幕动效及 `.qtheme` 一体包规范）。

> 本文档面向 **人类作者** 与 **AI 助手**（ChatGPT / Claude / Gemini 等）。将本文档作为上下文发给任意 AI，即可：
> 1. **从零生成**可直接导入「观页」使用的全局主题 JSON 或 `.qtheme` 主题包；
> 2. **转换第三方主题**（如阅读 Legado、源阅读、爱阅书香、微信读书风格、Figma/CSS 配色表等）为「观页」原生主题。

---

## 一、导入方式与文件格式

「观页」支持 **3 种**导入入口（路径：`设置 → 主题工坊 → 右上角菜单`）：

| 导入方式 | 适用场景 | 是否支持自定义图片 | 操作方法 |
| :--- | :--- | :--- | :--- |
| **粘贴纯 JSON / 主题口令**（最推荐给 AI 用） | 纯配色、纸纹、内置矢量底图、排版、标题/气泡/页眉页脚、SF Symbols 图标 | ❌（自动忽略图片字段） | 复制 AI 输出的纯 JSON（以 `{` 开头）→ 点「**粘贴主题口令**」即可直接导入 |
| **导入 `.json` 文件** | 同上，以文件形式分享 | ❌（自动忽略图片字段） | 点「**导入 .qtheme**」，选择 `.json` 文件（自动识别非 ZIP 清单） |
| **导入 `.qtheme` 主题包** | 包含自定义壁纸或自定义 PNG 图标的完整主题 | ✅ | 将 `theme.json` 与 `assets/` 打成标准 ZIP 并改后缀为 `.qtheme` → 点「**导入 .qtheme**」 |

### `.qtheme` ZIP 目录结构与安全限制

```text
我的主题.qtheme（本质为标准 ZIP 压缩包）
├── theme.json
└── assets/
    ├── app_bg.jpg           # 可选：全局书房壁纸（chrome.backgroundImageFilename）
    ├── paper_day.jpg        # 可选：日间阅读纸壁纸（readerPaper.backgroundImageFilename）
    ├── paper_night.jpg      # 可选：夜间阅读纸壁纸（readerPaper.darkBackgroundImageFilename）
    └── icon_bookshelf.png   # 可选：自定义槽位图标（iconOverrides.*.imageFilename）
```

打包校验限制与查找规则：
- ZIP 条目数 `<= 64`（目录条目也计入）；
- 解压后总大小 `<= 30 MB`；
- 禁止绝对路径（`/` 开头）或路径穿越（`..`）；
- 导入器先查找根目录的 `theme.json`；若不存在，则递归查找包内的 `theme.json`。图片资源放在所选清单同级的 `assets/` 目录内，JSON 中**只写纯文件名**（如 `"paper_day.jpg"`，不要写 `"assets/paper_day.jpg"`）；
- 图片建议尺寸：壁纸最长边 `<= 1600px`（JPG/PNG/WebP），图标 `<= 192×192px`（透明背景 PNG）。

为避免包内存在多份清单时选中非预期文件，建议每个主题包只放一份 `theme.json`。

命令行打包示例（macOS / Linux）：
```bash
cd MyThemeFolder   # 内含 theme.json 和 assets/
zip -r "../我的主题.qtheme" theme.json assets
```

> **轻量口令格式说明**：App 导出的 `GUANYE-THEME:v2:<Base64>` 本质是 `zlib(UTF-8 JSON)` 后做 Base64 编码；**AI 无需手动压缩**，直接输出纯 JSON 即可被「粘贴主题口令」原样识别导入。

---

## 二、铁律红线（AI 生成/转换必读）

本节的双模式和对比度要求是主题制作规范；导入器不会检查 `linkPaperColors` 是否开启，也不会计算色彩对比度，因此不符合这些要求的主题仍可能被导入。

1. **所有颜色必须是 6 位 RGB HEX 字符串**（如 `"#B83D2B"`）：
   - ✅ 允许：`"#F6EFE2"`、`"#181512"`（统一大写 `#RRGGBB`）
   - ❌ **严禁** 3 位缩写（`"#FFF"`）、8 位含透明度（`"#80F6EFE2"` / `"#FFF6EFE2"`）、`rgb()`、`rgba()`、`hsl()` 或英文颜色名；App 解析器严格要求 6 位十六进制，8 位色值会静默解析失败（变为 `nil`）。
2. **所有枚举字段区分大小写且必须精确命中下表 rawValue**：
   - Swift `JSONDecoder` 遇到任意未定义枚举值会导致**整份 JSON 解码失败**。不确定时请省略该字段（所有子字段都有安全默认值）。
3. **日夜双模式与可读性（WCAG 2.1）**：
   - 必须同时提供浅色与深色配色，并设置 `readerPaper.linkPaperColors = true`；
   - 日间正文建议暖纸底 + 深墨字，夜间正文建议深灰/深炭底 + 柔和浅灰字，**避免刺眼纯白 `#FFFFFF` 配纯黑 `#000000`**；
   - 正文文字与背景对比度必须 `>= 4.5:1`（护眼推荐 `7.0:1 ~ 13.0:1`）。
4. **导入行为**：
   - 导入时 App 会自动生成新的 `id`（UUID），强制将 `isBuiltIn` 设为 `false`、`version` 设为 `2`；
   - **纯 JSON 模式下不要填写不存在的图片文件名**，相关 `*Filename` 字段请设为 `null` 或省略，可改用内置零素材 `readerPaper.texture`（纸纹）和 `readerPaper.backdropArtwork`（国风/古籍矢量底图）。

---

## 三、完整 JSON Schema 与字段说明

### 顶层对象 `ThemePack`

下表中的数值范围用于主题创作和主题编辑器控件参考，不代表导入器会统一校验或拒绝越界值。排版预设在应用到阅读设置时会对字号、行距、段距和页边距限幅；例如 `chapterTitle.sizeDelta` 导入后会保留原值，阅读器按该值排版。

| 字段 | 类型 | 必填 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `version` | `Int` | 推荐 | `2` | 固定填 `2` |
| `name` | `String` | 否 | `"自定义主题"` | 主题名称，建议 2~10 字；省略时使用默认名称，空白名称在导入时按入口使用默认名称 |
| `tagline` | `String` | 推荐 | `"自定义书房主题"` | 一句话风格简介，建议 `<= 18` 字 |
| `isBuiltIn` | `Bool` | 否 | `false` | 外部主题固定填 `false` |
| `baseSkin` | `Enum` | 推荐 | `"tactileBookcraft"` | 底层骨架风格，见下方枚举 |
| `chrome` | `Object` | 推荐 | 默认对象 | 全局界面（书架/发现/设置/悬浮栏/有声舞台） |
| `readerPaper` | `Object` | 推荐 | 默认对象 | 阅读纸面、背景图、纸纹、底图、对话染色、听书高亮 |
| `chapterTitle` | `Object` | 推荐 | 默认对象 | 章节标题排版、装饰线、分拆章号、首字下沉 |
| `commentStyle` | `Object` | 推荐 | 默认对象 | 段评气泡与神评卡片样式 |
| `headerFooter` | `Object` | 推荐 | 默认对象 | 阅读页眉/页脚 6 槽位布局 |
| `typographyPreset` | `Object?` | 否 | `null` | 绑定排版预设（为 `null` 则切换主题时不改动用户字号/间距） |
| `iconOverrides` | `Object` | 否 | `{}` | 20 个可替换图标槽位映射（SF Symbol 或自定义 PNG） |

#### `baseSkin` 枚举值
- `"tactileBookcraft"`：实体书房（暖亚麻/胡桃木、柔和阴影、温润卡片）
- `"songInk"`：宋韵宣纸（高留白宣纸质感、细腻边框、古籍典雅气质）
- `"eInkGeek"`：墨水极客（电子纸高对比、硬朗描边、直角利落风格）

---

### 1. `chrome`（全局书房外壳）

| 字段 | 类型 | 范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `accentHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 浅色模式主强调色（按钮、徽章、进度条、选中态） |
| `canvasTintHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 浅色模式页面底色（建议低饱和浅色，如 `#F7F2E7`） |
| `darkAccentHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 深色模式主强调色（建议比浅色略提亮，如 `#D9704D`） |
| `darkCanvasTintHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 深色模式页面底色（建议深暗色，如 `#1C1917`） |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 全局壁纸文件名（仅 `.qtheme` 生效） |
| `backgroundBlur` | `Double` | `0` ~ `24` | `0` | 全局壁纸高斯模糊半径（pt） |
| `backgroundOverlayOpacity` | `Double` | `0.15` ~ `0.90` | `0.65` | 全局壁纸可读性蒙层浓度 |
| `cardCornerRadius` | `Double` | `8` ~ `26` | `18` | 全局卡片圆角（pt） |
| `cardOpacity` | `Double` | `0.55` ~ `1.0` | `1.0` | 全局卡片不透明度 |
| `shelfPlankStyle` | `Enum` | 见下 | `"warmWood"` | 书架层板材质 |
| `dockStyle` | `Enum` | 见下 | `"frostedCapsule"` | 底部悬浮导航栏样式 |
| `coverlessBookStyle` | `Enum` | 见下 | `"clothHardcover"` | 无封面本地书默认装帧 |
| `audiobookStageStyle` | `Enum` | 见下 | `"ambientGlow"` | 听书/有声书播放页舞台样式 |

**枚举值**：
- `shelfPlankStyle`: `"warmWood"`（暖木书板） \| `"darkWalnut"`（深胡桃木） \| `"minimalLine"`（极简细线） \| `"frostedGlass"`（磨砂托板） \| `"none"`（宣纸留白）
- `dockStyle`: `"frostedCapsule"`（磨砂胶囊） \| `"solidPaper"`（纸卡实色） \| `"compactIcons"`（极简纯图标）
- `coverlessBookStyle`: `"clothHardcover"`（布面精装竖排） \| `"threadBound"`（线装古籍蓝皮） \| `"modernMinimal"`（极简现代横排）
- `audiobookStageStyle`: `"ambientGlow"`（书房柔光） \| `"vinylStudio"`（黑胶唱片） \| `"paperDesk"`（宣纸案头）

---

### 2. `readerPaper`（阅读纸面与正文配色）

| 字段 | 类型 | 范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `backgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 日间阅读壁纸（仅 `.qtheme` 生效；未设夜间图时夜间也复用） |
| `darkBackgroundImageFilename` | `String?` | 文件名或 `null` | `null` | 夜间专属阅读壁纸（仅 `.qtheme` 生效） |
| `backgroundBlur` | `Double` | `0` ~ `20` | `0` | 阅读壁纸柔焦模糊（pt） |
| `backgroundTileMode` | `Bool` | `true` / `false` | `false` | 是否开启无缝平铺（适合小尺寸纸张纹理图） |
| `backgroundOverlayOpacity` | `Double` | `0.15` ~ `0.92` | `0.65` | 阅读壁纸护眼蒙层浓度 |
| `texture` | `Enum` | 见下 | `"none"` | 程序化纸张纹理（零素材开销） |
| `textureIntensity` | `Double` | `0.15` ~ `1.0` | `0.45` | 纸纹清晰度 |
| `backdropArtwork` | `Enum` | 见下 | `"none"` | 内置矢量装饰底图/古籍页框（零素材开销） |
| `linkPaperColors` | `Bool` | `true` / `false` | `false` | **重要**：设为 `true` 时切换主题才会应用下方的日夜纸面与正文色 |
| `lightBackgroundHex` | `String?` | `#RRGGBB` | `null` | 日间阅读纸底色 |
| `lightTextHex` | `String?` | `#RRGGBB` | `null` | 日间阅读正文墨色 |
| `darkBackgroundHex` | `String?` | `#RRGGBB` | `null` | 夜间阅读纸底色 |
| `darkTextHex` | `String?` | `#RRGGBB` | `null` | 夜间阅读正文墨色 |
| `dialogueColorHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 人物引号对话专属染色（`null` 则跟随正文墨色） |
| `ttsHighlightStyle` | `Enum` | 见下 | `"tintPill"` | 朗读/听书当前句高亮形态 |
| `ttsHighlightHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 朗读高亮色（`null` 则跟随主题强调色） |

**枚举值**：
- `texture`: `"none"`（无纹理） \| `"xuanPaper"`（宣纸纤维） \| `"kraft"`（牛皮纸） \| `"parchment"`（羊皮古卷） \| `"gridJournal"`（护眼方格）
- `backdropArtwork`: `"none"`（无底图） \| `"inkBamboo"`（淡墨竹影） \| `"mistyMountains"`（远山青黛） \| `"plumBlossom"`（梅枝宣纸） \| `"nightStardust"`（暗夜星尘） \| `"classicDoubleFrame"`（古籍双线页框）
- `ttsHighlightStyle`: `"tintPill"`（柔光底块） \| `"underline"`（底部细线） \| `"leftBar"`（左侧墨条）

---

### 3. `chapterTitle`（章节标题排版）

| 字段 | 类型 | 范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `alignment` | `Enum` | `"left"` \| `"center"` | `"left"` | 标题对齐方式 |
| `sizeDelta` | `Double` | `2` ~ `12` | `4` | 标题相对正文字号的增量（pt） |
| `colorHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 标题自定义颜色（`null` 则随正文或强调色） |
| `decoration` | `Enum` | 见下 | `"none"` | 标题装饰线/印章样式 |
| `topSpacing` | `Double` | `0` ~ `40` | `4` | 标题上方留白（pt） |
| `bottomSpacing` | `Double` | `10` ~ `36` | `18` | 标题下方留白（pt） |
| `splitChapterNumber` | `Bool` | `true` / `false` | `false` | 将「第十二章 灰雾之上」自动拆为小号眉题「第十二章」+ 大号主标题「灰雾之上」 |
| `fontFamily` | `Enum?` | 见下或 `null` | `null` | 标题独立字体（`null` 跟随正文字体） |
| `isBold` | `Bool` | `true` / `false` | `true` | 标题是否加粗 |
| `dropCapEnabled` | `Bool` | `true` / `false` | `false` | 章节首段首字放大下沉强调 |

**枚举值**：
- `decoration`: `"none"`（无装饰） \| `"thinLine"`（极简细线） \| `"doubleBookLine"`（古籍双线） \| `"cinnabarStamp"`（朱砂印记） \| `"bannerTint"`（淡底色带） \| `"diamondOrnament"`（居中菱纹）
- `fontFamily`: `"system"`（系统默认） \| `"pingfang"`（苹方） \| `"songti"`（宋体） \| `"kaiti"`（楷体）

---

### 4. `commentStyle`（段评气泡与神评卡片）

| 字段 | 类型 | 范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `bubbleStyle` | `Enum` | 见下 | `"brackets"` | 段末评论角标气泡样式 |
| `bubbleFillHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 气泡底色（`null` 自动取强调色淡染） |
| `bubbleTextHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 气泡文字色 |
| `bubbleBorderHex` | `String?` | `#RRGGBB` 或 `null` | `null` | 气泡描边色 |
| `bubbleCornerRadius` | `Double` | `3` ~ `12` | `7` | 气泡圆角（pt） |
| `bubbleFontScale` | `Double` | `0.58` ~ `0.92` | `0.72` | 气泡字号相对正文的比例 |
| `bubbleOpacity` | `Double` | `0.35` ~ `1.0` | `1.0` | 气泡整体不透明度 |
| `bubbleShowIcon` | `Bool` | `true` / `false` | `false` | 气泡内是否前置迷你评论小图标 |
| `minHotCommentCount` | `Int` | `1` ~ `50` | `1` | 仅当段评数 `>=` 该值时显示热评气泡 |
| `godCommentStyle` | `Enum` | 见下 | `"accentBar"` | 文内神评卡片样式 |

**枚举值**：
- `bubbleStyle`: `"brackets"`（古籍括弧） \| `"capsule"`（圆角胶囊） \| `"stamp"`（方形印章） \| `"minimal"`（极简角标）
- `godCommentStyle`: `"accentBar"`（竖线引用） \| `"tintedCard"`（淡底卡片） \| `"classicBox"`（古籍批注框）

---

### 5. `headerFooter`（阅读页眉/页脚 6 槽位）

| 字段 | 类型 | 范围 / 枚举 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `headerLeft` | `Enum` | 见下 | `"chapterTitle"` | 页眉左槽 |
| `headerCenter` | `Enum` | 见下 | `"none"` | 页眉中槽 |
| `headerRight` | `Enum` | 见下 | `"none"` | 页眉右槽 |
| `footerLeft` | `Enum` | 见下 | `"progressPercent"` | 页脚左槽 |
| `footerCenter` | `Enum` | 见下 | `"timeAndBattery"` | 页脚中槽 |
| `footerRight` | `Enum` | 见下 | `"pageNumber"` | 页脚右槽 |
| `fontSize` | `Double` | `9.0` ~ `15.0` | `11.5` | 页眉/页脚字号（pt） |
| `opacity` | `Double` | `0.20` ~ `0.95` | `0.55` | 页眉/页脚淡隐透明度 |
| `showHeaderDivider` | `Bool` | `true` / `false` | `false` | 页眉下方是否显示细分割线 |

**槽位枚举值**：
`"none"`（留空） \| `"bookTitle"`（书名） \| `"chapterTitle"`（章节名） \| `"progressPercent"`（进度 %） \| `"pageNumber"`（页码） \| `"time"`（时间） \| `"battery"`（电量） \| `"timeAndBattery"`（时间+电量）

---

### 6. `typographyPreset`（可选：主题绑定排版预设）

不需要绑定排版时设为 `null` 或省略。填写后，用户启用该主题时会同步应用到阅读设置；应用时字号、行距、段距和页边距会限幅到下表范围，主题包中保存的原始值不会被改写：

| 字段 | 类型 | 安全范围 | 默认值 | 说明 |
| :--- | :--- | :--- | :--- | :--- |
| `fontFamily` | `Enum` | `"system"` \| `"pingfang"` \| `"songti"` \| `"kaiti"` | `"songti"` | 正文字体 |
| `fontSize` | `Double` | `13` ~ `32`（推荐 `18`~`21`） | `19` | 正文字号（pt） |
| `lineSpacing` | `Double` | `4` ~ `24`（推荐 `8`~`14`） | `10` | 行距（pt） |
| `paragraphSpacing` | `Double` | `6` ~ `32`（推荐 `12`~`18`） | `14` | 段距（pt） |
| `horizontalMargin` | `Double` | `12` ~ `40`（推荐 `20`~`26`） | `22` | 左右页边距（pt） |
| `firstLineIndentEnabled` | `Bool` | `true` / `false` | `true` | 是否开启首行缩进两字符 |

---

### 7. `iconOverrides`（可选：20 个交互图标槽位）

类型为字典 `{ "<slotKey>": { "symbolName": "...", "imageFilename": null, "useOriginalColors": false } }`：
- 纯 JSON 主题请仅使用 iOS **SF Symbols**（填 `symbolName`，`imageFilename` 置 `null`）；
- `.qtheme` 主题包可同时指定 `assets/` 内的 PNG 文件名（`useOriginalColors: true` 保留原彩，`false` 按主题文字/强调色自动染色）。

| 分组 | 精确 `slotKey` | 含义 | 默认 SF Symbol |
| :--- | :--- | :--- | :--- |
| 底部栏 | `tabBookshelf` | 书架 | `books.vertical.fill` |
| 底部栏 | `tabDiscover` | 发现 | `safari` |
| 底部栏 | `tabSettings` | 设置 | `gearshape` |
| 底部栏 | `tabSearch` | 搜索 | `magnifyingglass` |
| 阅读器 | `readerBack` | 返回 | `chevron.left` |
| 阅读器 | `readerAutoPage` | 自动翻页 | `play.circle` |
| 阅读器 | `readerSearch` | 书内搜索 | `magnifyingglass` |
| 阅读器 | `readerSourceSwitch` | 切换书源 | `arrow.triangle.2.circlepath` |
| 阅读器 | `readerBookmark` | 书签 | `bookmark` |
| 阅读器 | `readerTOC` | 目录 | `list.bullet` |
| 阅读器 | `readerComments` | 章评 | `bubble.left.and.bubble.right` |
| 阅读器 | `readerTTS` | 听书 | `headphones` |
| 阅读器 | `readerNight` | 日夜切换 | `moon.fill` |
| 阅读器 | `readerTypography` | 排版设置 | `textformat.size` |
| 设置页 | `settingsSources` | 开源书源 | `doc.text.magnifyingglass` |
| 设置页 | `settingsAPI` | 自有 API | `server.rack` |
| 设置页 | `settingsReplace` | 净化规则 | `wand.and.stars` |
| 设置页 | `settingsWiFi` | Wi-Fi 传书 | `wifi` |
| 设置页 | `settingsWebDAV` | WebDAV 云备份 | `externaldrive.badge.icloud` |
| 设置页 | `settingsPrivacy` | 隐私锁 | `faceid` |

---

## 四、第三方主题转换映射指南

将其他阅读器主题转换成「观页」主题时，按以下规则做字段转换与色彩清洗：

### A. 颜色格式清洗（必须执行）
1. **8 位 `#AARRGGBB`（Android / Legado 常见）** → 去掉前两位 Alpha，保留后 6 位 `#RRGGBB`。例：`#E6F4E9D8` → `#F4E9D8`；若该色代表背景蒙层/卡片透明，可把 `0xE6 / 255 ≈ 0.90` 填到对应 `Opacity` 字段。
2. **Android 有符号 32 位 ARGB 整数（如 `-1184275`）** → 先转无符号 32 位十六进制 `n & 0xFFFFFFFF`，再取低 24 位 `n & 0xFFFFFF` 格式化为 `#RRGGBB`。例：`-1184275` → `0xFFEDEBED` → `#EDEBED`。
3. **3 位 `#RGB`** → 每位翻倍为 `#RRGGBB`（如 `#333` → `#333333`）。
4. **仅含单模式（只给了日间或只给了夜间）** → 自动补全另一套和谐的配套配色：
   - 原主题只有浅色：保留原色作 `light*` / `chrome.accentHex` / `canvasTintHex`，并按同色相低明度生成深色 `dark*`（底色亮度 `L ≈ 0.08~0.12`，文字亮度 `L ≈ 0.78~0.85`，强调色适当提高明度、微降饱和度）。
   - 原主题只有深色：保留原色作 `dark*`，并按同色相高明度柔和纸色补全 `light*`。

### B. Legado（阅读 3.0）主题字段对照表

#### 1) Legado App 界面主题（`themeConfig`）
| Legado 字段 | 观页字段 | 转换说明 |
| :--- | :--- | :--- |
| `themeName` | `name` | 主题名 |
| `isNightTheme` | 决定写入浅色还是深色槽 | `false` 写 `accentHex`/`canvasTintHex`；`true` 写 `darkAccentHex`/`darkCanvasTintHex`，并补全另一模式 |
| `accentColor` | `chrome.accentHex` / `darkAccentHex` | 转 6 位 HEX |
| `backgroundColor` / `primaryColor` | `chrome.canvasTintHex` / `darkCanvasTintHex` | 优先取 `backgroundColor` 作画布底色 |
| `bottomBackground` | `chrome.dockStyle` | 若与底色相近用 `"solidPaper"`，偏通透用 `"frostedCapsule"` |

#### 2) Legado 阅读排版主题（`readConfig`）
| Legado 字段 | 观页字段 | 转换说明 |
| :--- | :--- | :--- |
| `name` | `name` | 主题名 |
| `bgStr`（`bgType == 0` 颜色） | `readerPaper.lightBackgroundHex`（或夜间 `darkBackgroundHex`） | 转 6 位 HEX，并设 `linkPaperColors: true` |
| `bgStr`（`bgType == 1/2` 纹理或图片） | `readerPaper.texture` 或 `backgroundImageFilename` | 若用户未附带图片，按名称语义映射到 `xuanPaper`/`kraft`/`parchment`/`gridJournal`；若打包 `.qtheme` 则把图片放 `assets/` |
| `bgAlpha`（`0~100`） | `readerPaper.backgroundOverlayOpacity` | `clamp(bgAlpha / 100.0, 0.15, 0.92)` |
| `textColor` | `readerPaper.lightTextHex`（或夜间 `darkTextHex`） | 转 6 位 HEX |
| `titleMode`（`0` 左 / `1` 居中 / `2` 隐藏） | `chapterTitle.alignment` | `1` → `"center"`，其余 → `"left"` |
| `titleSize`（Legado 增量） | `chapterTitle.sizeDelta` | `clamp(titleSize, 2, 12)` |
| `titleTopSpacing` / `titleBottomSpacing` | `chapterTitle.topSpacing` / `bottomSpacing` | 限幅至 `0~40` / `10~36` |
| `textSize` | `typographyPreset.fontSize` | 限幅至 `13~32` |
| `lineSpacingExtra` | `typographyPreset.lineSpacing` | 限幅至 `4~24` |
| `paragraphSpacing` | `typographyPreset.paragraphSpacing` | 限幅至 `6~32` |
| `paddingLeft` / `paddingRight` | `typographyPreset.horizontalMargin` | 取均值并限幅至 `12~40` |
| `paragraphIndent` | `typographyPreset.firstLineIndentEnabled` | 非空缩进字符串 → `true`，空串 → `false` |
| `tipHeaderLeft/Middle/Right` & `tipFooterLeft/Middle/Right` | `headerFooter.header*` & `footer*` | Legado 枚举映射：`0` 无→`none`，`1` 书名→`bookTitle`，`2` 章节→`chapterTitle`，`3` 时间→`time`，`4` 电量→`battery`，`5` 进度→`progressPercent`，`6` 页码→`pageNumber`，`7` 电量+时间→`timeAndBattery` |
| `showHeaderLine` | `headerFooter.showHeaderDivider` | 布尔直映射 |

### C. 其他阅读器 / 通用设计稿（香色闺阁 / 源阅读 / 爱阅书香 / CSS / Figma）
- **品牌主色 / Primary / Tint** → `chrome.accentHex` & `chrome.darkAccentHex`
- **背景色 / Background / Surface** → `chrome.canvasTintHex` & `chrome.darkCanvasTintHex`
- **阅读底色 / Paper** → `readerPaper.lightBackgroundHex` & `darkBackgroundHex`（记得 `linkPaperColors: true`）
- **正文色 / Foreground / Ink** → `readerPaper.lightTextHex` & `darkTextHex`
- **强调引用/对话色** → `readerPaper.dialogueColorHex` / `chapterTitle.colorHex`
- **极简/墨水风格** → `baseSkin: "eInkGeek"`、`cardCornerRadius: 10~12`、`shelfPlankStyle: "minimalLine"`
- **古风/典籍风格** → `baseSkin: "songInk"`、`texture: "xuanPaper"`、`backdropArtwork: "inkBamboo"` 或 `"classicDoubleFrame"`、`coverlessBookStyle: "threadBound"`、`chapterTitle.decoration: "doubleBookLine"` 或 `"cinnabarStamp"`
- **现代书房/护眼暖调** → `baseSkin: "tactileBookcraft"`、`shelfPlankStyle: "warmWood"` 或 `"darkWalnut"`、`dockStyle: "frostedCapsule"`

---

## 五、完整可用示例（可直接复制粘贴测试导入）

```json
{
  "version": 2,
  "name": "霁蓝松雪",
  "tagline": "雨后天青宣纸与古籍双线题头",
  "isBuiltIn": false,
  "baseSkin": "songInk",
  "chrome": {
    "accentHex": "#2C5E7A",
    "canvasTintHex": "#EEF3F5",
    "darkAccentHex": "#6DA8C9",
    "darkCanvasTintHex": "#11161A",
    "backgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundOverlayOpacity": 0.65,
    "cardCornerRadius": 16,
    "cardOpacity": 1.0,
    "shelfPlankStyle": "minimalLine",
    "dockStyle": "frostedCapsule",
    "coverlessBookStyle": "threadBound",
    "audiobookStageStyle": "paperDesk"
  },
  "readerPaper": {
    "backgroundImageFilename": null,
    "darkBackgroundImageFilename": null,
    "backgroundBlur": 0,
    "backgroundTileMode": false,
    "backgroundOverlayOpacity": 0.65,
    "texture": "xuanPaper",
    "textureIntensity": 0.40,
    "backdropArtwork": "mistyMountains",
    "linkPaperColors": true,
    "lightBackgroundHex": "#EDF2F4",
    "lightTextHex": "#1F2A33",
    "darkBackgroundHex": "#11171C",
    "darkTextHex": "#C3CED6",
    "dialogueColorHex": "#2B5670",
    "ttsHighlightStyle": "leftBar",
    "ttsHighlightHex": "#2C5E7A"
  },
  "chapterTitle": {
    "alignment": "center",
    "sizeDelta": 5,
    "colorHex": "#244D66",
    "decoration": "doubleBookLine",
    "topSpacing": 10,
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
    "bubbleCornerRadius": 8,
    "bubbleFontScale": 0.72,
    "bubbleOpacity": 0.90,
    "bubbleShowIcon": false,
    "minHotCommentCount": 1,
    "godCommentStyle": "classicBox"
  },
  "headerFooter": {
    "headerLeft": "chapterTitle",
    "headerCenter": "none",
    "headerRight": "bookTitle",
    "footerLeft": "progressPercent",
    "footerCenter": "timeAndBattery",
    "footerRight": "pageNumber",
    "fontSize": 11.5,
    "opacity": 0.55,
    "showHeaderDivider": true
  },
  "typographyPreset": {
    "fontFamily": "songti",
    "fontSize": 19,
    "lineSpacing": 11,
    "paragraphSpacing": 15,
    "horizontalMargin": 22,
    "firstLineIndentEnabled": true
  },
  "iconOverrides": {
    "tabBookshelf": {
      "symbolName": "book.closed.fill",
      "imageFilename": null,
      "useOriginalColors": false
    },
    "readerBookmark": {
      "symbolName": "bookmark.fill",
      "imageFilename": null,
      "useOriginalColors": false
    }
  }
}
```

---

## 六、给其他 AI 的即用 Prompt 模板

### 模板 1：让 AI 按风格从零生成主题
```text
请严格按照上面提供的《「观页」全局主题编辑与转换规范（Schema v2）》，为我设计一套主题：
- 主题风格：【这里填写，例如：京都抹茶禅意 / 赛博暗夜霓虹 / 民国旧报刊 / 敦煌壁画】
- 要求：
  1. 只输出一个合法、无注释的纯 JSON 代码块（不要写尾逗号），方便我直接复制到「观页 → 主题工坊 → 粘贴主题口令」导入；
  2. 所有颜色严格使用 6 位 #RRGGBB，严禁 8 位色值；
  3. 同时配好浅色与深色两套配色，linkPaperColors 设为 true，保证文字与背景对比度 >= 7:1；
  4. 所有枚举值必须严格来自规范文档，不造词；不使用外部图片，优先搭配内置 texture 和 backdropArtwork；
  5. 输出 JSON 后，用 3 句话说明配色思路与适用阅读场景。
```

### 模板 2：让 AI 转换第三方阅读器主题（Legado / 其他 App）
```text
请严格按照上面提供的《「观页」全局主题编辑与转换规范（Schema v2）》，把下面这份外部主题转换为「观页」可直接导入的 Schema v2 纯 JSON：

【把原主题 JSON / CSS / 配色描述粘贴在这里】

转换要求：
1. 若原主题含 #AARRGGBB 或 Android 负整数颜色，必须按规范清洗为 6 位 #RRGGBB；
2. 若原主题只有日间或夜间单套配色，请保持相同色相与审美，自动补齐另一套高可读性配色，并开启 linkPaperColors: true；
3. 若原主题引用了本地图片但未提供文件，请把 *Filename 设为 null，并用最贴近质感的内置 texture / backdropArtwork 替代；
4. 所有枚举与数值必须落在规范合法范围内，只输出一个无注释的合法 JSON 代码块，并在最后简短列出做了哪些字段映射或妥协。
```

---

## 七、AI 输出前自检清单

- [ ] JSON 语法合法（无 `//` 注释、无多余尾逗号、UTF-8 编码）
- [ ] `version` 为 `2`，`isBuiltIn` 为 `false`，`name` 非空
- [ ] 所有 `*Hex` 字段均为 `null` 或严格的 6 位 `"#RRGGBB"`
- [ ] `readerPaper.linkPaperColors` 为 `true` 且日夜 4 个纸/字 HEX 全部齐全、对比度 `>= 4.5:1`
- [ ] 所有枚举字段（`baseSkin`、`shelfPlankStyle`、`dockStyle`、`coverlessBookStyle`、`audiobookStageStyle`、`texture`、`backdropArtwork`、`ttsHighlightStyle`、`alignment`、`decoration`、`fontFamily`、`bubbleStyle`、`godCommentStyle`、`headerFooter.*`）与规范逐字一致
- [ ] 纯 JSON 模式下所有 `*ImageFilename` 均为 `null`；`.qtheme` 模式下所有引用的文件名均存在于 `assets/` 且总解压体积 `<= 30 MB`
