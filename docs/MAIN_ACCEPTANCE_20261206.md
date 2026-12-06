# 观页 main 集成与当前版本验收（2026-12-06）

结论：整批源分支修复、正文首句修复及后续评审修复已进入主工作区 `main`。以下精确代码版本在 iPhone、iPad 的完整本地自动化回归和独立模拟器构建中通过，可作为后续新功能的开发基线；保留本文列出的警告和未覆盖条件。

**完整受测提交：`e4ea348d43d557e6ac8e8a01b559b50d2aae14d6`。**

本文是该代码版本之后的文档记录，不改变生产代码或测试。最终交付 HEAD、相对受测提交的文件差异与工作区状态另存于证据目录 `delivery.json`。历史 348 项和 370 项结果保留其原有版本语境，不作为本轮通过证明。

## 集成范围

工作区为 `/Users/a138/orca/workspaces/1/main`，分支为 `main`。用户授权范围为“一并接入源分支已有整批修复，再接收首句修复”。下列提交均已核对为完整受测提交的祖先，详见 `final-integration.json`。

| 阶段 | 提交 | 说明 |
| --- | --- | --- |
| 原 main | `0c47cc0a7c32c8a0c63663bd934da031a29f5719` | 接入前基线 |
| 整批源分支修复 | `e65b83bdd315d1a6518311887806e3323fb519bf` | 隐私、缓存、主题、读听等既有实现 |
| 正文首句修复 | `222fbb7926ad0785e2b7094b0b51c3eee28a0de9` | 父提交为 e65b83b；仅完整标题匹配可去重，保留正文语义标点 |
| 渲染夹具尺寸 | `917751c38703f099d9a37b8a8103ac4fc2574f9e` | 四组 UI 承载测试使用实际 scene 尺寸 |
| 后续评审修复集成 | `7a7246620f3fed10475a35383b0cd52b601fbbc8` | 包含 c8dd718 与 7a72466 两次合入；早期结果不覆盖其新增差异 |
| 最终受测版本 | `e4ea348d43d557e6ac8e8a01b559b50d2aae14d6` | 三个测试文件的 iPad 等待、OCR 和分享证据校验调整，无生产代码变更 |

首句修复的典型夹具：章节名“第一章 风雪夜归人”不再删除正文首句“风雪夜归人。”；独立且完整重复的标题仍去重。回归覆盖 TextPaginator 两个重载、ReaderViewModel 实际加载/搜索与相邻预览、HTML 段落、段评及 UTF-16 搜索坐标、分页和尾文保留。原 worker 同输入红绿证据为修复前 5 项失败，修复后 44 个用例声明、46 次参数化执行全部通过。本轮在集成版本重新执行完整测试。

## 最终测试与构建

环境：macOS 27.0.1，Xcode 27.2（27B52），iOS 27.2 模拟器。测试沿用正常模拟器本地签名，未禁用签名或修改核心签名配置。完整测试没有 only-testing、skip-testing 或源码排除项；两台设备串行执行。

| 运行 | 时间（Asia/Shanghai） | 结果 | 数量 |
| --- | --- | --- | --- |
| final-ipad，iPad Air 11-inch (M4) | 19:00:10–19:04:15 | PASS，退出码 0 | 242 XCTest + 149 Swift Testing = 391 项；参数化展开 393 次；失败、跳过、预期失败均为 0 |
| final-iphone，iPhone 18 Pro Max | 19:04:49–19:08:15 | PASS，退出码 0 | 同上，391 项 / 393 次全部通过 |
| final-build，Debug generic iOS Simulator | 19:08:31–19:10:11 | BUILD SUCCEEDED，退出码 0 | 独立构建，不以测试阶段构建代替 |

三次运行开始和结束时均为干净的 e4ea348，记录的受控输入哈希均为 `7c347a8ad721f14fbaaf22dc33738f3ce13b549c9c1046fccbf48b5ddaec9174`。完整命令、退出码、起止 SHA/状态/输入哈希位于 `logs/final-ipad.json`、`logs/final-iphone.json`、`logs/final-build.json`。逐例结果和诊断由各 `final-*-tests.json`、`final-*-summary.json`、`final-*-report.json` 与原始 xcresult 保存。

- iPhone 模拟器：`0ABF6856-30C5-4D70-89BD-46DF1542E955`。
- iPad 模拟器：`6C1FA276-A5A6-4052-938A-032C8F3F54BB`。
- 3000 章 TOC 基准：iPad 0.074 秒，iPhone 0.081 秒，均满足原有小于 3 秒断言。
- 六项本地依赖 checkout 干净且与 `Package.resolved` 的精确 revision 一致：FFmpegKit、KSPlayer、PunycodeSwift、swift-psl、SwiftSoup、ZIPFoundation。使用已有缓存并关闭自动解析/更新。
- `git diff --check 0c47cc0..e4ea348` 与 `bash -n scripts/verify.sh` 通过。

## 阅读、双模式、iPad 与启动证据

最终两份 xcresult 各导出 81 张 PNG、16 张联系表，共 162 张截图、32 张联系表；已检查全部联系表及关键原图。覆盖书房列表/书封/引文/书源、阅读 HUD/搜索/设置/目录、切书后 B 和隐私暂停状态、主题工坊/编辑器的暖亚麻与胡桃木及反向日夜纸色、全屏预览、保存失败/重试、视频暂停/错误/笔记、凭据状态/独立隐私遮罩、真实系统 TXT/qtheme 分享面板。在所检查的受控夹具中未发现新的明显视觉阻断。

每台设备 79 张截图采用实际 scene 尺寸：iPhone 为 1320×2868，iPad 为 1640×2360。每台另有 2 张 MangaPrivacy 固定承载尺寸（iPhone 1170×2532、iPad 780×1688），这些固定尺寸截图不能作为完整 iPad 漫画布局通过的证据。凭据状态夹具也是窗口内的窄面板，不推导所有生产凭据页面的布局均已验证。

独立构建产物通过 XcodeBuildMCP 安装并启动于两台模拟器，记录于 `launch-evidence.json` 和 `launch/`。iPad 首次安装时模拟器已关闭，启动模拟器后安装/启动成功，失败尝试一并保留。iPhone 启动画面保留原有 4 本藏书及绿色强调外观；iPad 显示暖亚麻空书架。没有清空原有模拟器数据；默认双模式结论来自前述受控渲染夹具。

分享测试经真实 Bookshelf/ThemeStudio 父页面呈现系统面板，截图前要求实际渲染出导出文件标题，再以受控 native dismissal delegate 事件验证清理。这些 UIHostingController/受控事件证据不等同于手工导航或滑动手势端到端验收。

## 失败记录及测试夹具调整

早期 917751c 的完整 iPhone 结果为 354 项通过，iPad 为 352 通过、2 失败；随后 7a72466 的定向运行复现了两项失败。这些旧结果保留在 full-iphone、full-ipad、investigate-ipad 中，由最终 e4ea348 的完整双设备结果替代。

e4ea348 只修改三个测试文件：

- MediaCacheLifecycleTests：以 ContinuousClock 的 10 秒上限等待 loopback 请求，未满足前置条件时抛错，避免原先等待约 2 秒后继续错误的 A/B 请求次序。仍检查请求归属及缓存行为。调查时还出现过真实 loopback 请求超时，不能把此次测试等待调整说成修复了生产网络故障。
- MediaPlayerRenderingTests：iPad 原图中“继续视频”实际存在，但全图 OCR 漏识别；按中心控件区域的原生像素做 OCR，保留暂停/继续和禁止错误回退的原有文字断言。
- ShareSheetLifecycleTests：增加真实导出文件标题可见性等待与断言，避免系统分享服务尚未画出时只截到背景。原有控制器、文件生命周期与清理检查保留。

上述改动前后未跳过测试或删除内容断言；受影响的 34 项 iPad 定向回归先通过，随后才提交并运行最终完整回归。

## 警告与条件限制

- 两次最终完整测试各有 3 条 AVAudioSession 主线程 Runtime Warning，涉及同步音频会话操作可能阻塞 UI。测试通过不代表已消除该性能风险。
- 编译/调查日志仍有既有的 `nonisolated(unsafe)`、SDK 弃用、未使用值/Sendable 捕获修改以及 pkg-config/sdl2 等诊断；运行日志也含图片解码 `-17102`、系统分享 sandbox/OSStatus 等模拟器或 framework 消息。未将所有来源笼统判为无害。
- 当前只有 iOS 27.2 runtime；iOS 26 部署下限未在 iOS 26 runtime 实测。
- 未验证真机、分发签名、硬件生物识别、音量键、来电/Siri/蓝牙/真实音频路由、系统切换快照、真实 Files provider 授权，或真实外部书源/API/AI/WebDAV/WKWebView 登录。
- 本地协议/loopback 与注入失败测试验证受控逻辑，不代表上述外部服务互通。没有对外推送、建 PR 或发布。
- JavaScriptCore 纯 CPU 无限循环仍不能被公开 API 抢占；有界 worker 和调用 deadline 只缓解资源边界，不代表彻底修复。原计划中旧 Cookie/历史音频数据迁移歧义等限制继续保留。

## 持久证据与复用

证据根目录：`/Users/a138/.orca/artifacts/novelreader-main-acceptance-20261206-6a958c2d/`。

主要入口为 `验收记录.md`、`delivery.json`、`COMMANDS.md`、`final-integration.json`、`final-environment.json`；原始结果为 `final-iphone.xcresult`、`final-ipad.xcresult`、`final-build.xcresult` 与 `logs/`。视觉证据在 `final-iphone-screenshots/`、`final-ipad-screenshots/` 和对应 `*-sheets/`；各自 `inventory.json` 记录尺寸和用例归属。

`SHA256SUMS` 与 `evidence-index.json` 覆盖持久文件；`summary-evidence.zip` 收录摘要、命令/日志、最终截图/联系表和元数据，不打包原始 xcresult 或重复附件导出目录。原始结果包仍保留在根目录。首句修复原始红绿证据另存于 `/Users/a138/.orca/bots/bot-23/artifacts/first-sentence-fix-20261206-5c07175c/`。

后续新功能生产代码应从完整受测提交 e4ea348（或仅追加本文档的 main 后继提交）创建独立工作区。新功能的新增代码仍需自己的回归，不沿用本次通过数证明新功能已完成。
