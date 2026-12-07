**观页 NovelReader Bug 汇总 · 2026-12-07**

审查对象为 /Users/a138/Desktop/1，分支 fix/page-turn-animation，提交 6ab615bca7e312824e0d168c3ed4bd49ff39883d。三个子代理分别检查阅读与分页、导入与书源、听书与同步；主代理交叉核对生产代码并统一执行模拟器验证。最终列出 11 项确认缺陷（3 项 P1、8 项 P2），另保留 1 项需要确认产品规则的统计现象。

审查及回归验证阶段未修改生产源码或原有测试，没有提交修复、推送或创建 PR。测试探针仅写在 /tmp/nr-code-audit-20261207-1bty74q1 的项目副本中。审查结束时原仓库工作区干净、HEAD 未变。本次仅将结果归档为此汇总文档，下列缺陷尚未修复。副本中的 125 个生产/工程文件与原文件 SHA-256 全部相同，连同 50 个原有测试文件共比较 175 个输入文件，均一致。详见 [audit-inputs.json](/tmp/nr-code-audit-20261207-1bty74q1/audit-inputs.json)。

问题速览：

| 编号 | 优先级 | 问题 |
| --- | --- | --- |
| 1 | P1 | 并发追加 Wi-Fi 音频会覆盖已接收文件，并写入重复章节序号 |
| 2 | P1 | WebDAV 旧快照会采用并发恢复后的新版本，覆盖刚接受的云端数据 |
| 3 | P1 | 切换书源后，旧源批量缓存的迟到响应会污染新源章节 |
| 4 | P2 | 滚动阅读不写回阅读锚点，也不消费搜索定位锚点 |
| 5 | P2 | 动画期间的外部翻页被丢弃，画面与已保存进度分离 |
| 6 | P2 | 听书切章失败后，新章节身份会继续朗读旧章节正文 |
| 7 | P2 | 起点为 0 的音频内嵌首章失去结束边界 |
| 8 | P2 | 最后一集跳过片尾时，界面结束但没有暂停实际输出 |
| 9 | P2 | Legado 已配置的目录/正文下一页规则没有执行 |
| 10 | P2 | Legado 搜索词的编码会拆分查询参数并破坏 GBK 中文 |
| 11 | P2 | 段落高亮改色后会命中旧颜色的页面位图 |

验证结果：

| 验证 | 结果 | 证据 |
| --- | --- | --- |
| 原有完整测试，未加入探针 | 400 个测试、含参数展开共 402 次执行，全部通过，0 跳过 | [完整结果包](/tmp/nr-audit-20261207-6ab615b.xcresult)、[日志](/tmp/nr-audit-20261207-6ab615b.log) |
| 第一批 9 个探针 | 9 个目标行为断言失败；没有前置条件失败 | [第一批日志](/tmp/nr-code-audit-20261207-1bty74q1/AuditProbes.log)、[结果包](/tmp/nr-code-audit-20261207-1bty74q1/AuditProbes.xcresult) |
| 第二批 6 个探针 | 6 个目标行为断言失败；没有前置条件失败 | [第二批日志](/tmp/nr-code-audit-20261207-1bty74q1/AuditExtraProbes.log)、[结果包](/tmp/nr-code-audit-20261207-1bty74q1/AuditExtraProbes.xcresult) |
| 听书失败重试控制加强后单独复跑 | 确认新增一条实际语音输出且恢复播放，仍输出错误章节正文 | [加强控制日志](/tmp/nr-code-audit-20261207-1bty74q1/AuditTTSControl.log)、[结果包](/tmp/nr-code-audit-20261207-1bty74q1/AuditTTSControl.xcresult) |

运行环境为 Xcode 27.2、iPhone 18 Pro Max / iOS 27.2 Simulator。15 个不同探针中，14 个覆盖以下 11 项缺陷，另 1 个验证文末的统计口径现象。失败是用例以正确行为作为预期后揭示的缺陷，不是编译失败。这里使用实际生产实现、受控本地服务或 URLProtocol 服务替身；播放输出替身捕获实际生产调用，避免真实发声。未声称完成真机、外网书源或真实 WebDAV 服务的端到端验收。

1. **[P1] 并发追加 Wi-Fi 音频会覆盖已接收文件，并写入重复章节序号。**

   触发：Wi-Fi 传书会话已有一本普通有声书时，通过两个标签页同时上传同扩展名的不同音轨，或在上一批未完成时再次拖入文件。服务器对请求分别建立 Task；两个处理都会在插入章节前读到相同的 chapters.count，并在 await Provider 期间交错。文件名只由章节序号和秒级时间组成，冲突时删除或原子替换旧文件。

   位置：[WiFiTransferView.swift:222](/Users/a138/Desktop/1/NovelReader/Views/Settings/WiFiTransferView.swift:222)（222–237）、[LocalAudioProvider.swift:144](/Users/a138/Desktop/1/NovelReader/Providers/LocalAudioProvider.swift:144)（144–157）、[WiFiTransferServer.swift:233](/Users/a138/Desktop/1/NovelReader/Providers/WiFiTransferServer.swift:233)。

   实测：原始 iOS Provider 对两份不同有效 WAV 并发追加，两个结果均为 track_0002_8570.wav，第一份音频的保存字节已变成另一份；CLI 按 View 顺序驱动时，还复现了 3 条 Chapter 但 totalChapters 为 2。探针：[AuditProviderExtraProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditProviderExtraProbes.swift)，testConcurrentWiFiAppendsDoNotReplaceAnAlreadyAcceptedTrack；补充证据：[audio.log](/tmp/nr-provider-review-20261207/audio.log)。

   修复：同一本书的追加流程串行执行，或在 await 前可靠预留序号；落盘使用独立 UUID 文件名。只修改文件名会留下重复序号和错误集数。

2. **[P1] WebDAV 旧快照会采用并发恢复后的新版本，覆盖刚接受的云端数据。**

   触发：退出阅读器生成自动备份快照 A；上传挂在 MKCOL 时，进入设置恢复云端 v2 的 A+B。恢复先合并本地并接受版本 v2，旧上传继续后才读取版本基线，拿 v2 为旧 A 快照执行条件写入。设置页 isBusy 与自动协调器 activeTask 各自隔离，因此该交错可达。

   位置：[WebDAVSyncService.swift:416](/Users/a138/Desktop/1/NovelReader/Providers/WebDAVSyncService.swift:416)（416–421，读取基线过晚），恢复接受基线在 [同文件:515](/Users/a138/Desktop/1/NovelReader/Providers/WebDAVSyncService.swift:515)；入口为 [ReaderView.swift:331](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:331) 和 [WebDAVSettingsView.swift:144](/Users/a138/Desktop/1/NovelReader/Views/Settings/WebDAVSettingsView.swift:144)。

   实测：真实 buildPayload/uploadBackup/restoreBackup，URLProtocol 严格实现 If-Match。恢复新增 1 本、本地共 2 本、基线 v2 均通过控制；释放旧上传后，云端主备份不再包含 B。此结论针对云端备份内容被删除，本地刚恢复的 B 仍存在。探针：[AuditWebDAVRaceProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditWebDAVRaceProbes.swift)。

   修复：同一端点和账号的上传与恢复共用协调器，取得串行操作所有权后再生成快照，并将快照与其接受版本绑定。只锁网络方法、仍使用等待前旧快照，不足以保证正确。

3. **[P1] 切换书源后，旧源批量缓存的迟到响应会污染新源章节。**

   触发：启动批量离线缓存，趁请求未返回切换书源，等新源目录及正文加载后再收到旧响应。批量任务捕获旧源和目录元数据，写回时却只按整数索引选当前 self.chapters。换源没有取消该任务或更新源代次。

   位置：[ReaderViewModel.swift:569](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderViewModel.swift:569)（569–572）；切源替换当前目录在 [同文件:706](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderViewModel.swift:706)。

   实测：真实 CustomAPIProvider 与本地 HTTP 服务控制回包；按换源页面相同的 SwiftData 章节替换顺序后调用真实 reloadAfterSourceSwitch。新正文已正确展示并缓存 NEW SOURCE BODY，放行旧请求后新记录被改为 OLD SOURCE BODY；再次 loadChapter 也显示旧正文。探针：[AuditReaderProbes.swift:10](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditReaderProbes.swift:10)。

   修复：换源前取消相关工作，结果提交校验源代次和目标 Chapter UUID，避免目录重建后复用相同索引。

4. **[P2] 滚动阅读不写回阅读锚点，也不消费搜索定位锚点。**

   触发：滚动模式读到章中后部再退出或切换分页；或搜索本章末尾唯一关键词并选择结果。视口滚动不推进 currentCharOffset；搜索能算出非零偏移，但视口不跟随。

   位置：[ReaderView.swift:913](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:913)（913–923，仅换章回顶与 TTS 定位），[同文件:969](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:969)（969–971，可见性只记录 AI 段落）。

   实测：直接托管生产 ReaderView，验证加载完成且正文高度超过三屏。UIScrollView 真实滚到 65% 后，VM 和 Book 偏移仍为 0；搜索章末目标后 VM 偏移已推进，滚动视口仍为顶部 -62。探针：[AuditScrollProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditScrollProbes.swift)，2 tests。

   修复：统一段落/字符锚点；可见位置写回现有延迟保存，搜索、书签与恢复锚点驱动 scrollTo。

5. **[P2] 动画期间的外部翻页被丢弃，画面与已保存进度分离。**

   触发：覆盖/自定义仿真模式下连续按音量翻页。音量监控 0.15 秒后接受下一次，覆盖动画需要 0.34 秒。apply 先记 lastObservedSwiftUIPage，再因已有动画直接返回；结束时没有执行待处理导航，后续重渲染又将它当成旧值忽略。

   位置：[InteractiveReaderPageController.swift:230](/Users/a138/Desktop/1/NovelReader/ReaderEngine/InteractiveReaderPageController.swift:230)（230–232），相同页过滤在 225–227，完成路径 919–977 无补执行。

   实测：两次真实 vm.turnPageForward 与容器 apply 后，模型与持久化均为第 2 页，动画结束、再应用同状态后实际显示仍为第 1 页。探针：[AuditTransitionProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditTransitionProbes.swift)。

   修复：动画中保留最新导航请求，完成后执行；请求真正接受或排队前不要标记为已观察完成。

6. **[P2] 听书切章失败后，新章节身份会继续朗读旧章节正文。**

   触发：朗读 A 正文时跳到 B，B 加载失败后点击播放。章节索引和标题已改为 B，paragraphs 和 paragraphIndex 仍保留 A。失败重试会恢复旧段落。

   位置：[TTSPlayer.swift:876](/Users/a138/Desktop/1/NovelReader/ReaderEngine/TTSPlayer.swift:876)（876–880），错误分支 920–923，恢复旧段落的分支在 756–760。

   实测：注入加载断网及可记录语句的静音语音输出；加强控制后确认点击播放确实新增一条语句并恢复 isPlaying，新增语句仍是 A 正文，当前索引为 B。探针：[AuditPlaybackProbes.swift:10](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditPlaybackProbes.swift:10)，以 AuditTTSControl.log 为更严格的复跑证据。

   修复：章节身份和正文在成功后原子提交；或清空旧正文，使失败后播放重试目标章。

7. **[P2] 起点为 0 的音频内嵌首章失去结束边界。**

   触发：含多个内嵌章节的本地音频，第一章从 0 开始。设置结束偏移时要求 byteOffset 大于 0，导致第一章被当作整文件，时长被 AVPlayerItem 完整时长覆盖。

   位置：[TTSPlayer.swift:1356](/Users/a138/Desktop/1/NovelReader/ReaderEngine/TTSPlayer.swift:1356)（1356–1358），时长覆盖在 1804–1806，结束边界检测在 1857–1859。

   实测：12 秒静音 WAV，以导入器相同章节模型表示 [0,6]、[6,12] 两段，通过真实 AVPlayerItem 就绪路径，首章 audioDuration 实际为 12 秒，预期 6 秒。没有声称实际导入并完整播放 M4B。探针：[AuditPlaybackProbes.swift:51](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditPlaybackProbes.swift:51)。

   修复：从 0 开始的有效本地分段同样设置终点；分段时长与完整 asset 时长独立。

8. **[P2] 最后一集跳过片尾时，界面结束但没有暂停实际输出。**

   触发：最后一集设置片尾跳过 30 秒、未开启章节结束睡眠，播放进入片尾范围。终止分支只改状态、保存进度，没有暂停或清理 streamPlayer。

   位置：[TTSPlayer.swift:1483](/Users/a138/Desktop/1/NovelReader/ReaderEngine/TTSPlayer.swift:1483)（1483–1490），片尾触发在 1873–1876。

   实测：真实生产周期观察器回调收到 120 秒文件的 90 秒 tick；控制器完成状态通过，但可捕获调用的播放器输出意图仍为 true，pause 请求为 0。验证的是生产调用链和输出生命周期，不是声音听测。探针：[AuditPlaybackExtraProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditPlaybackExtraProbes.swift)。

   修复：末集正常终止统一暂停或清理实际输出，再保存完成状态。

9. **[P2] Legado 已配置的目录/正文下一页规则没有执行。**

   触发：导入 nextTocUrl 或 nextContentUrl 有值的分页书源。字段已解码，但 Provider 都只提取首次响应后返回，因此缺少后页目录或半章正文；不完整正文还会被作为完整章节缓存。

   位置：[LegadoProvider.swift:381](/Users/a138/Desktop/1/NovelReader/Providers/Legado/LegadoProvider.swift:381)（381–393，目录），[同文件:443](/Users/a138/Desktop/1/NovelReader/Providers/Legado/LegadoProvider.swift:443)（443–459，正文）。两个字段除模型声明外没有其他消费位置。

   实测：真实 Provider 和规则引擎，受控 JSONPath 夹具；目录只得到第一章，正文只得到上半段，两个下一页 URL 均未请求。探针：[AuditProviderProbes.swift:68](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditProviderProbes.swift:68)，2 tests。

   修复：逐页评估 next 规则并合并内容，解析相对最终 URL 的链接；加入去重、已访问集合、页数界限与取消检查，异常截断不要标记成完整缓存。

10. **[P2] Legado 搜索词的编码会拆分查询参数并破坏 GBK 中文。**

    触发：UTF-8 书源搜索 A&B+C#D，或 GBK 书源搜索「三体」。UTF-8 使用适合整个查询串的 urlQueryAllowed 编码参数值，保留 & 和 +；GBK 将字节转 Unicode scalar 再按 Unicode 字母分类，部分高位字节未转义后又被 URL 层按 UTF-8 编码。

    位置：[LegadoNetwork.swift:382](/Users/a138/Desktop/1/NovelReader/Providers/Legado/LegadoNetwork.swift:382)（382–395）。

    实测：生产请求中 q 值变成 A、后半部分成为额外参数；「三体」应为 %C8%FD%CC%E5，实际为 %C3%88%C3%BD%C3%8C%C3%A5。探针：[AuditProviderProbes.swift:46](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditProviderProbes.swift:46)，2 tests。

    修复：按参数值编码，目标编码 bytes 只保留 ASCII unreserved 字节，其余逐字节百分号转义，避免用 Unicode 分类已编码字节。

11. **[P2] 段落高亮改色后会命中旧颜色的页面位图。**

    触发：给同一段加朱砂色高亮，退出选择使页面入缓存，再改为蓝色并退出选择。数据已存为蓝色，但缓存键只包含高亮条数，继续命中旧红色图像；选择期间缓存关闭，可能暂时看起来正确。

    位置：[ReaderPageViewController.swift:191](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderPageViewController.swift:191)；210–211 直接返回缓存，高亮映射变化没有改变 renderToken。

    实测：真实 VM 改色及生产渲染缓存；无缓存红蓝两图像素确实不同，但改色后的缓存调用仍复用旧 RenderedPageEntry，图像与新蓝色渲染不相同。探针：[AuditReaderProbes.swift:71](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditReaderProbes.swift:71)。

    修复：缓存键加入完整高亮映射的稳定签名，或高亮变化时更新专用渲染代次。

**待确认的统计口径，不计入上述 11 项缺陷。**

[ReadingSession.swift:141](/Users/a138/Desktop/1/NovelReader/Models/ReadingSession.swift:141) 先剔除单次不足 30 秒的记录再计算连续天数。已复现同一天 20+20+20 秒使「今日阅读」为 1 分钟，「连续打卡」为 0 天。现有产品文档和测试未说明门槛要求单次还是每日累计。若打卡应按每日累计满 30 秒，应先按 dayKey 汇总再判断；如果要求单次满 30 秒，应在界面明确。探针：[AuditAppProbes.swift](/tmp/nr-code-audit-20261207-1bty74q1/NovelReaderTests/AuditAppProbes.swift)。

**验证的边界与已排除项。**

未把已有文档明确记录的纯 CPU JavaScript 无法被公开 JSC API 抢占计为新发现。普通章节切换已有 chapterLoadGeneration 防护，未误报为通用串章。没有证据支持删除播放中书籍后 SwiftData 必然崩溃；保留模型读写与关系访问验证未崩溃。漫画和视频范围未找到足够高置信的新增问题。绿色原有测试没有覆盖本报告中的交错与边界，不代表这些功能整体不可用，也不是本轮更改造成的回归。

建议先处理 1–3 的内容/备份覆盖，再处理滚动定位、动画状态、听书生命周期和书源兼容。后续实施时，每项用对应探针转绿验证，并按项目要求逐项提交。
