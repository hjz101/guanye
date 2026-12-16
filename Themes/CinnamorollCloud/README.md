# 玉桂狗主题包

由 `孤岛主题-玉桂狗.cay` 全量改造并按 `docs/AI_THEME_PROMPT_GUIDE.md`（Schema v5）适配的观页可导入主题包，缺失的深色全局壁纸、手账 Tab 图标、4 枚阅读器 HUD 图标、默认书架封面、启动动效与手账小组件均已按观页 iOS 27 液态玻璃 UI 风格补全生成。

## 素材与适配一览

- `theme.json`：Schema v5 全量配置（对齐最新 `AI_THEME_PROMPT_GUIDE.md`），包含 `surfaceTokens`、`chrome`（含 `canvasGlowIntensity`）、`settingsCard`（透明 PNG 日/夜贴纸角花 `ornamentCSS` + 柔光 `iconBadgeCSS`）、`readerPaper`、`chapterTitleCSS`（内嵌礼盒玉桂狗标题图）、`commentBubbleCSS`（浅/深双模玉桂狗气泡）、`godCommentCSS` 与 `chapterBar.customCSS`（右下角透明玉桂狗角标贴纸）、`headerFooter`、`typographyPreset` 与全部 **69 个全站 `iconOverrides`**。
- `assets/bg_light.jpg` / `bg_dark.jpg`：浅色延续原主题奶油柔蓝壁纸；深色按同构图补全生成星夜深蓝玉桂狗壁纸。
- `assets/paper_light.jpg` / `paper_dark.jpg`：浅色保留晴空云朵水彩纸；深色在原夜读云朵图基础上重校至高对比深海夜空色调，确保深色正文对比度 > 12:1。
- `assets/cover_light_1.jpg` / `cover_dark_1.jpg`：补全浅/深双模默认书架封面池。
- `assets/icon_tab_*.png`（5 枚）：原 4 枚 Tab 矢量图高分辨率透明化居中，并按同一手绘贴纸画风补全第 5 枚「手账」图标 `icon_tab_journal.png`。
- `assets/icon_hud_*.png`（12 枚）+ `icon_extra_*.png`（3 枚）：复用并去噪居中原 11 枚阅读器贴纸，同时按同画风补全缺失的 4 枚阅读器 HUD 图标（书内搜索、书签、AI 伴读、正文高亮）。
- `loader/cinnamoroll_heart.guanyeloader`：封装原 24 帧爱心棒棒糖玉桂狗 GIF 动图，直接绑定为阅读器加载动画（包内名称「玉桂狗爱心加载」）。
- `splash/cinnamoroll_cloud.guanyesplash`：补全纯离线 HTML+CSS 云朵礼盒启动动画（包内名称「云朵礼盒启幕」）。
- `widgets/cinnamoroll_journal.guanyewidget.json`：补全浅/深双模液态玻璃手账小组件（显示名「云朵阅读手账」）。
- `bundle.json`：绑定内置伴读白噪音 `builtin.ambient.breezeLeaves`（竹林清风）。
- `主题展示.png`：浅/深双模视觉与素材总览图。

## 字体说明

原 `.cay` 内的 `AI楷.ttf`（29.2 MB）超出观页单字体 25 MB 导入上限；`将军体.ttf`（15.6 MB）为标题展示体且打包进 `fonts/` 时会自动绑定到正文排版，影响长文阅读并显著增大包体积，因此本次采用系统苹方正文 + 楷体章节标题，保持 `.qtheme` 体积轻巧（约 4.5 MB）。

## 导入方式

直接导入同目录的 `玉桂狗.qtheme`（可通过「文件」App 分享至观页、Wi-Fi 传书或「外观与主题 → 导入主题文件」一键导入全套壁纸、图标、加载动画、启动动画、小组件与伴读白噪音）。
