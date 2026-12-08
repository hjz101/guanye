# 第二轮缺陷修复计划

**Goal:** 修复 `docs/BUG_REVIEW_20261208.md` 中 19 项缺陷，留下生产路径回归测试及可回滚的逻辑提交。

**Architecture:** 按目录持久化、OPDS、阅读交互/PDF、搜索与 AI/朗读划分责任。三个子代理只修改指定模块，主代理维护搜索与 AI/朗读并串行运行模拟器测试，避免同时占用同一测试宿主。

**Tech Stack:** Swift 6、SwiftUI、SwiftData、UIKit/CoreText、PDFKit、XCTest/Swift Testing。

**Spec:** `docs/BUG_REVIEW_20261208.md`；仓库工作准则见 `AGENTS.md`。

## 约束

- 每个逻辑完整的修复验证通过后提交；不引入与修复无关的重构或依赖。
- 保留 TXT 完整目录身份检查、隐私锁与异步取消保护。
- OPDS 凭据使用稳定 catalog ID 关联的 Keychain；继续限制 HTTPS，禁止跨来源泄漏凭据。
- 界面继续使用 AppSkinPalette、书房组件与现有字体层级；涉及界面时检查浅深两种外观。

## 任务与验收

- [x] **#1 目录稳定身份**：`Models/Book.swift` 的 `mergeOnlineDirectory` 按唯一稳定 URL 迁移缓存，身份改变清理正文/评论，更新字节字段。回归覆盖头部插章、URL 变化及重复 URL。
- [x] **#2/#3 更新雷达**：`Views/Bookshelf/BookshelfUpdateRadar.swift` 在排队时捕获 provider 对应 descriptor，目录/正文写入各自核对完整源身份，正文另核对章节 UUID/URL。回归通过受控 continuation 固定换源顺序。
- [x] **#19 TXT 恢复**：`Providers/WebDAVSyncService.swift` 仅优先接受目录身份正确的同 UUID 记录，否则寻找唯一完全匹配目标；歧义继续待恢复。回归覆盖 UUID、文件名快捷匹配和多个候选。
- [x] **#7/#8 OPDS 认证与列表**：`OPDSCatalogStore.swift`、`OPDSBrowserView.swift` 保存/读取同一稳定 ID 的真实凭据；父列表观察共享 store 并交给编辑器。用生产浏览器请求断言 Authorization，用托管列表验证保存后刷新。
- [x] **#9/#10 OPDS 兼容**：`OPDSClient.swift`、`OPDSCatalogStore.swift` 获取/解析 OpenSearch 描述文档，选择 acquisition 模板并安全编码搜索词；下载支持无后缀地址并根据媒体类型/响应确认格式，拒绝 HTML 登录页。使用 URLProtocol 固定请求与响应。
- [x] **#4/#5 PDF**：`PDFReaderView.swift` 双向同步实际页码；`ReaderView.swift` 外层统一结束会话与恢复 idle timer。分别托管真实 PDFReaderView 与 ReaderView 验证滚页保存和前台退出。
- [x] **#14/#15 点击配置**：`TapZoneActions.swift` 消费 none；`ReaderPageViewController.swift` 在动画期间也先解析配置，再排队真实翻页动作。真实两个控制器回归覆盖 none、反向翻页、中心翻页及非翻页动作。
- [x] **#16 补充汉字**：`ReaderTextSelection.swift` 将任一 UTF-16 单元定位到覆盖它的 Unicode scalar。回归使用实际 CoreText hit test，并覆盖高低代理单元和后续字符。
- [x] **#6 AI 回退**：`AIReadingCompanionService.swift` 的普通 JSON 成功回退通过 onDelta 发送一次完整答案，再结束 conversation；已有流式用例确保不重复。
- [x] **#17 双声线**：`TTSDialogueSplitter.swift` 保留唯一 dialogue segment；用生产 synthesize 调用验证对白声线，原 narration 路径继续有效。
- [x] **#11/#12/#13 搜索**：`LocalLibrarySearchService.swift`、`LocalLibrarySearchCoordinator.swift` 保存原文位置与稳定章节身份，ID 不使用 snippet 相对偏移；`SourceSearchView.swift` → `MainTabView.swift` → `ReaderView.swift` → `ReaderViewModel.swift` 传递同一个目标并复用现有搜索/书签定位。搜索直接在原文执行大小写/音标不敏感匹配，片段按实际 UTF-16 边界高亮。
- [x] **#18 人物志**：`BookCharacterEntry.swift` 使用可迁移的可选历史字段；`BookCharacterStore.swift` 按章节保存版本并返回截止当前章节的只读投影，早期查询和 prompt 不含后期摘要/别名；旧记录无法还原的早期信息保守隐藏。

## 执行步骤

1. 报告探针迁为 `NovelReaderTests/BugReview*RegressionTests.swift`，在修复前实际执行并确认目标断言失败；补充边界使用模块专用测试文件。
2. 每个模块实施最小修复，由主代理串行执行对应 XCTest 类和已有相关测试，失败则先定位根因再调整。
3. 集成后执行 `scripts/verify.sh`，审查全部差异，记录测试数量、失败与环境边界；为每个逻辑完整的修复创建 Git commit。

可复用命令（将测试类附加到 xcodebuild 的 only-testing 参数）：

```sh
xcodebuild test -project NovelReader.xcodeproj -scheme NovelReader -destination 'platform=iOS Simulator,id=<当前可用设备 UDID>' -parallel-testing-enabled NO -only-testing:NovelReaderTests/BugReviewLibraryRadarRegressionTests
./scripts/verify.sh
```
