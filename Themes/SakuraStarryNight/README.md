# 樱雪星夜主题包

由 `孤岛主题-樱雪星夜.cay` 全量改造并按 `docs/AI_THEME_PROMPT_GUIDE.md`（Schema v5）适配的观页可导入主题包，保留原主题的日间落樱微雪与夜间绣球星河双模视觉体系、`汇文明朝体` 字体及 4 态底部导航图标，并补全缺失的手账 4 态 Tab 图标、浅/深默认封面、双模启动动画、樱雪星芒加载动画、手账小组件与伴读白噪音绑定。

## 素材与适配一览

- `theme.json`：Schema v5 全量配置（对齐最新 `AI_THEME_PROMPT_GUIDE.md`），含 `surfaceTokens`、`chrome`（浅色樱粉 `#D66B8A` / 深色星紫 `#A89BF6` + `canvasGlowIntensity`）、`settingsCard`（日樱/夜月绣球透明水彩 PNG 角花 `ornamentCSS` + 柔光 `iconBadgeCSS`）、`readerPaper`、`chapterTitleCSS`（日间樱花环 / 夜间星月纹章双模自动切换）、`commentBubbleCSS`（浅/深双模透明 PNG 猫耳气泡）、`godCommentCSS` 与 `chapterBar.customCSS`（右下角水彩透明角标贴纸）、`headerFooter`、`typographyPreset`（绑定 `Huiwen-mincho`）及全部 **69 个全站 `iconOverrides`**。
- `assets/bg_light.jpg` / `bg_dark.jpg`：原主题日间粉蓝云樱与夜间星河樱瓣全局壁纸。
- `assets/paper_light.jpg` / `paper_dark.jpg`：原主题日间樱花猫耳与夜间绣球星夜猫耳阅读纸张。
- `assets/cover_light_1.jpg` / `cover_dark_1.jpg`：按同水彩画风新生成的浅/深双模默认书架封面池。
- `assets/icon_tab_*.png`（20 枚）：原 4 个 Tab 的完整 4 态图标（浅未选/浅选中/深未选/深选中，共 16 枚）+ 按完全一致线宽与 sRGB 色值绘制的第 5 枚「手账」4 态图标（4 枚）。
- `fonts/Huiwen-mincho.ttf`：完整打包原 `汇文明朝体`（23.3 MiB），导入后自动注册并绑定到正文排版预设。
- `splash/sakura_starry_splash.guanyesplash`：补全纯离线日/夜双模启动动画（包内名称「樱雪星夜启幕」）。
- `loader/sakura_starry_loader.guanyeloader`：采用 `customSticker`（`bounce` 轻盈弹跳）透明水彩樱花猫耳捧书贴纸加载动画（包内名称「樱猫捧书加载」）。
- `widgets/sakura_starry_journal.guanyewidget.json`：补全内嵌日樱/夜星双模猫耳透明水彩吉祥物的液态玻璃手账小组件（显示名「樱雪阅读手账」）。
- `bundle.json`：绑定内置伴读白噪音 `builtin.ambient.nightRain`（听雨书斋）。
- `主题展示.png`：双模视觉、4 态图标与纹章总览图。

## 导入方式

直接导入同目录的 `樱雪星夜.qtheme`（支持系统「文件」App 分享至观页、Wi-Fi 传书或「外观与主题 → 导入主题文件」一键导入）。
