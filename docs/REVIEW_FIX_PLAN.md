# 复审缺陷修复计划（2026-12-06）

基线：`b684201`；目录：`/Users/a138/orca/workspaces/1/arapaima-fix`；分支：`hjz101/bugfix-impl`。
本计划仅覆盖复审确认的八类缺陷及已授权的订阅覆盖缺口。

## Global Constraints

- 只修改上述隔离 worktree；不操作原审查会话、其他 worktree，不推送、不合并。
- 最小修复，保留现有隐私代次、Cookie sourceKey 隔离、订阅保存失败回滚和主题资产所有权。
- 回归测试先确认正确失败，再改生产实现；使用正常签名，单一 xcodebuild lane。
- 每个逻辑完整的改动验证后创建 Git commit；不要把未验证的改动一并提交。
- 不扩张到旧审查六十项或未被授权的新观察；不宣称解决 JSC 纯 CPU 无限循环。
- UI 沿用 AppSkinPalette、bookSerif、Study 组件；若修改呈现路径，验收暖亚麻及胡桃木两种外观。
- 子代理不得继续派代理；总活跃代理不超过四个，实施代理串行，评审由控制器派发。
- 所有测试只用隔离模型、临时文件和 fake Security，不读写用户真实密钥。

## Task 1: 阅读、TTS 与媒体恢复

负责文件：ReaderView.swift、ReaderViewModel.swift、ChapterCommentsSheet.swift（如需要）、TTSPlayer.swift、MangaReaderView.swift、VideoPlayerView.swift，以及对应回归测试。

1. 首次本地批注：ReaderView 的提交与 provider 仅查现有 chapterComments.anchors，丢弃未入数组的 local-chapter-N/local-para-N fallback。允许仍属于当前章节的 fallback，保留章节身份校验；旧 sheet 不得写入新章节。测试真实提交入口及首次本地 TXT/EPUB 保存，而不是仅测试原有 addLocalNote。
2. 文本 TTS：jumpToChapter 的纯文本分支误写 audioResumeSeconds，留下上一章 currentCharOffset。恢复文本字符偏移归零，不改变独立的音频进度。以非零字符偏移、无 Reader 同步回调启动文本 TTS 并跳章验证。
3. 媒体恢复：漫画与视频 bootstrap 无条件重复使用初始 A 章 payload，隐私恢复后可能将其标为 B。初始资源绑定章节且仅消费一次；后续恢复使用匹配资源或重新解析当前章节。覆盖漫画 A→B→锁定→继续，以及视频 A→B→切 C 未完成→锁定→继续。保留现有 epoch 门禁。

分别提交批注、TTS 偏移、媒体初始资源三个逻辑改动。控制器评审前写完整测试与自查报告。

## Task 2: 主题退出、凭据迁移与订阅保护

负责文件：ThemeStudioView.swift、ReaderSettingsSheet.swift、ThemeEditingSession.swift（如需要）、AIReadingCompanionService.swift、BookSourceSubscriptionStore.swift，以及对应回归测试。

1. 主题退出失败：两个父页面在 session.finish 返回 false 后 discard 并清空 session，丢草稿和导入资产。失败时保留并恢复可编辑 session/呈现，或退出前门禁；只有明确放弃才 discard。对两个父页面的实际退出路径验证写失败、草稿及图片仍在、恢复写权限后可重试，不能只重复 session 级 finish 测试。
2. AI 旧密钥迁移：首次目标 default profile Keychain 读失败，profiles v2 仍落盘；重试与重启都不再迁移旧 key。确保目标确认不存在后能继续迁移，并在重启后恢复待迁移状态；不把旧 key 拷给普通新 profile，不覆盖已有目标；用户明确改写/清空或删除迁移目标后，不得在下一次启动复活旧 key。使用 fake Security，覆盖失败→恢复→retry 及失败→重启→恢复。
3. 订阅：refreshAll 在 await 前构造 byURL，下载期间新增同 URL 的本地记录会被 unique upsert 覆盖。await 后从真实 ModelContext 获取当前记录，统一进行 baseline 保护；保留局部回滚及 enabled 的用户选择。用受控 fetch continuation 在等待中插入并保存本地源，验证 name/rawJSON/enabled 不被覆盖。

分别提交主题退出、AI 迁移、订阅保护三个逻辑改动。控制器评审前写完整测试与自查报告。

## Task 3: Cookie、规则解析与同源端口

负责文件：LegadoRuntimeStore.swift、LegadoRuleEngine.swift、CustomAPIProvider.swift，以及必要的 PSL 资源/小型组件、对应测试。

1. Cookie 公共后缀：现有 suffix 检查接受 Domain=com，导致同一 sourceKey 内从 evil.com 注入 victim.com。使用成熟 PSL 数据/现有平台能力，拒绝 public suffix Domain，不能仅黑名单 com 或按两段域名判断。保留合法 example.test 共享域以及 localhost/IP host-only cookie。覆盖多级公共后缀、通配符/例外/私有后缀及正常子域。已检索 Dashlane/SwiftDomainParser、ekscrypto/SwiftPublicSuffixList、ameshkov/swift-psl 及 PSL 官方规范；采用成熟的 ameshkov/swift-psl 之 PublicSuffixList 产品（固定 v1.1.215），通过 SPM 引用并提交解析锁文件；不自制公共后缀匹配器。该版本捆绑 ICANN/PRIVATE 及通配/例外规则。目标仅拒绝 public-suffix Domain，host-only 不走此限制；同时清理本 jar 中历史已接收的非法 Domain 记录，避免升级后继续传播。
2. Regex 后缀：$.title##[(]##X 对 a(b 应输出 aXb；通用括号栈误把字符类中的左括号入栈。后缀解析区分 escape、character class、真正分组；replacement 保持 opaque。保留已有 [##]+ 及含 &&、||、##、引号的 replacement 兼容。
3. Custom API：nil 端口与显式默认 443/80 同源，仍携带 Bearer；非默认异端口、异协议和异主机不带凭据。URLProtocol 检查实际请求。

分别提交 Cookie 域验证、Regex 后缀、API 默认端口三个逻辑改动。控制器评审前写完整测试与自查报告。

## 最终验收

- 每个任务完成后进行规格与代码质量评审，修复后定向复验。
- 对本计划全量 diff 做最终独立评审；运行正常签名完整测试，保留 3000 章段评基准。
- 记录实际通过数量、日志/xcresult、提交、仍需真机验证事项；不复用历史绿测作为本轮证据。

## 实施与验收记录

以下为本轮九个逻辑修复的最终提交，均位于 `hjz101/bugfix-impl`；生产代码评审与全量测试范围为 `b684201..a6a18ec`。

| 提交 | 修复与回归覆盖 |
| --- | --- |
| `d0d8775` | 首次本地 TXT/EPUB 章节及段落批注可保存；拒绝 A→B、A→B→A 后的旧 sheet 提交。 |
| `2ea8c73` | 文本 TTS 跳章清零字符偏移，保留独立的音频秒数；覆盖无 Reader 同步回调的真实跳章入口。 |
| `ea567fc` | 漫画/视频初始资源绑定章节且仅消费一次；隐私恢复使用匹配资源或重解析，拒绝过期加载结果。 |
| `1707b56` | 订阅下载完成后重读 ModelContext，保护等待期间新增的同 URL 本地源及其启用状态。 |
| `949d8fc` | 持久化 AI 旧凭据的待迁移目标，支持失败后重试、重启恢复；不覆盖现有目标，也不复活用户明确清空/删除的凭据。 |
| `0babdae` | 主题编辑器父页面退出保存失败时保留原 session、草稿和导入资产，恢复呈现并允许重试；覆盖两个父页面及两种外观。 |
| `ea4e717` | 使用固定版本 swift-psl 校验 Domain Cookie 的公共后缀，覆盖脚本、响应、浏览器同步及历史 jar；补充 Unicode/IDNA、私有后缀、通配与例外规则。 |
| `c46ee64` | Regex 后缀区分字符类、转义和真正分组；replacement 保持原文，兼容其中的分隔符与引号。 |
| `a6a18ec` | API 同源比较使用有效端口；默认 443/80 双向等价，异主机/协议/有效端口仍不发送 Bearer。 |

上述修复均有先失败、后通过的定向回归；Task 3 最终组合为 20 个唯一测试，未将重复运行累加。

### 本轮全量测试

2026-12-06 在上述隔离目录，以正常签名执行以下命令（未禁用签名或 Keychain entitlement）：

```sh
xcodebuild -project NovelReader.xcodeproj -scheme NovelReader \
  -destination 'platform=iOS Simulator,id=0ABF6856-30C5-4D70-89BD-46DF1542E955' \
  -derivedDataPath /tmp/nr-dd-b7 -jobs 2 -parallel-testing-enabled NO \
  -resultBundlePath /tmp/nr-review-fixes-full-20261206.xcresult test \
  > /tmp/nr-review-fixes-full-20261206.log 2>&1
```

- 进程退出码 0，`TEST SUCCEEDED`；xcresult 确认 **370 passed / 0 failed / 0 skipped / 0 expected failures**，即 223 个 XCTest 加 147 个 Swift Testing 测试。
- 模拟器：iPhone 18 Pro Max，iOS 27.2；本轮运行包含阅读器、媒体及主题编辑器双模式回归。
- `batchTOCParses3000QidianStyleChaptersFast` 通过，用时 **0.064 秒**，保留原有小于 3 秒断言。
- 日志：`/tmp/nr-review-fixes-full-20261206.log`；结果包：`/tmp/nr-review-fixes-full-20261206.xcresult`；摘要：`/tmp/nr-review-fixes-full-20261206.summary.json`。
- `git diff --check b684201..a6a18ec` 通过。原有四项依赖锁未变；新增 swift-psl `1.1.215`，及其资源生成器声明的 PunycodeSwift `3.0.0` 解析锁，app 仅链接 PublicSuffixList 产品。

### 独立评审结论

- Task 1：规格 PASS、代码质量 PASS；Task 2：规格 PASS、质量 Approved；Task 3：规格 PASS、质量 Approved。
- 完整组合 `b684201..a6a18ec`：**PASS / Approved**，无新增 Critical、Important 或要求修改代码的 Minor 问题。评审者独立查询同一 xcresult，再次确认 370 项全部通过。
- Task 2 报告中关于图片解码诊断的表述错误已更正并复核关闭；这只是报告修正，未为此重跑测试或改动生产代码。
- 本地过程报告保存在 `.superpowers/sdd/REVIEW_FIX_PLAN/`：`task-1-review.md`、`task-2-review.md`、`task-3-review.md` 与 `aggregate-review.md`；该目录沿用仓库既有忽略规则，不混入代码提交。

### 警告与适用边界

- 测试通过不代表日志无告警。全量日志仍含 AVAudioSession 主线程同步调用诊断；xcresult 汇总为三条 runtime warning。另有图片解码 `-17102`、`unrecognised property key` 及模拟器/framework 消息，部分来源未确定，不将其认定为新缺陷，也不笼统归为已证明无害。既有 TTS 注解、SDK deprecated 与 pkg-config 提示未在本轮扩张修复。
- 真机音频中断、音量键、WKWebView 实际登录及 iPad 系统分享呈现仍需对应设备验收；模拟器回归不等同于真机结论。
- 不推断历史上已写入 profiles v2、但没有待迁移标记的安装应自动迁移：无法区分旧迁移失败与用户主动清空。这类历史歧义状态需手动重填密钥，避免旧密钥复活。
- 本轮不宣称解决 JSC 纯 CPU 无限循环，也不把旧审查约六十项重新定义为全部关闭。本节记录形成时未推送、未合并，原审查会话及其它 worktree 未修改。

### 主工作区后续接入与重验

上述评审修复已随 `7a7246620f3fed10475a35383b0cd52b601fbbc8` 进入主工作区 main。完整受测后继提交为 `e4ea348d43d557e6ac8e8a01b559b50d2aae14d6`；iPhone/iPad 各 391 项（参数化展开各 393 次）全部通过，独立模拟器构建通过，真实 iPad 系统分享呈现有新截图。精确命令、持久结果包、双模式证据、3 条音频会话 Runtime Warning 和仍未覆盖的真机/外部服务条件见 [main 当前版本验收](MAIN_ACCEPTANCE_20261206.md)。本节 370 项保留为原评审组合的历史结果，不复用为当前 main 的通过证明。
