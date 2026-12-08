**观页 NovelReader 第二轮代码审查 · 2026-12-08**

审查目录：`/Users/a138/Desktop/1`。分支：`fix/page-turn-animation`。审查基线：`88a99bbf74ede3b44464332e1b3f8db558203857`。本轮由三个子代理分别检查阅读交互、书源与文件格式、听书与同步，主代理补查跨书搜索和书架更新雷达，交叉复核生产入口并统一运行探针。

确认 **19 项缺陷：3 项 P1、16 项 P2**。其中 16 项由 iOS 模拟器探针复现，2 项 OPDS 兼容问题由生产代码 CLI 探针与官方协议/实现确认，1 项跨书搜索定位问题由完整入口链路静态确认。P1 表示应优先处理的目录/正文持久化错配；P2 表示明确可达的功能错误或特定条件下的行为偏差。

本轮审查未修改生产源码、工程配置或原有测试；本轮新增报告。审查探针均放在隔离副本 `/tmp/nr-code-audit-20261208-88a99bb`。探针完成后的输入核验中，原仓库与隔离副本的 233 个生产、工程、资源和原有测试输入文件 SHA-256 一致，见 [输入核验清单](/tmp/nr-code-audit-20261208-88a99bb/audit-verified-inputs.json)。以下问题均未在本轮修复。

报告收尾期间，原工作区出现了其他并行编辑的导入与 Wi-Fi 传书相关生产文件和测试改动。这些文件未被本轮审查操作写入，也不纳入报告提交；本文的执行证据对应上述基线，不代表已验证这些后续改动。

**问题速览**

| 编号 | 优先级 | 问题 | 确认证据 |
| --- | --- | --- | --- |
| 1 | P1 | 目录重新编号后，旧正文缓存被绑定到新章节 | 模拟器，真实 ReaderViewModel 加载 |
| 2 | P1 | 更新雷达的迟到目录响应覆盖换源后的目录 | 模拟器，受控异步响应 |
| 3 | P1 | 更新雷达的迟到预缓存正文污染新源同索引章节 | 模拟器，受控异步响应 |
| 4 | P2 | PDF 滚页不回写页码，退出后保存旧页 | 模拟器，真实 PDFReaderView/PDFView |
| 5 | P2 | PDF 退出漏清理常亮和阅读会话 | 模拟器，真实 ReaderView 外层生命周期 |
| 6 | P2 | AI 普通 JSON 回退成功后，答案没有进入气泡及后续历史 | 模拟器，生产服务与请求状态 |
| 7 | P2 | OPDS 账号密码没有用于受保护书库的请求 | 模拟器，真实浏览视图请求捕获 |
| 8 | P2 | 新增 OPDS 书库后，当前书库列表不刷新 | 模拟器与 CLI，生产 store |
| 9 | P2 | OPDS 将 OpenSearch 描述文档误当搜索模板 | CLI、官方规范与入口链路 |
| 10 | P2 | Calibre-Web 无扩展名下载地址被请求前拒绝 | CLI、官方实现与入口链路 |
| 11 | P2 | 同章多个正文搜索结果生成相同 ID | 模拟器，真实跨书搜索服务 |
| 12 | P2 | 跨书搜索点击结果丢失正文/段落定位 | 完整生产入口链路静态确认 |
| 13 | P2 | Unicode 折叠后的搜索偏移错误套用原文 | 模拟器，生产 matcher |
| 14 | P2 | 九宫格“无动作”仍会呼出菜单或翻页 | 模拟器，两个生产控制器入口 |
| 15 | P2 | 原生翻页动画期间绕过九宫格配置 | 模拟器，生产控制器动画与手势入口 |
| 16 | P2 | 双击补充平面汉字会选中前一个不相关词 | 模拟器，真实 CoreText 命中链路 |
| 17 | P2 | 独立成段的引号对白使用旁白声线 | 模拟器，生产合成调用捕获 |
| 18 | P2 | 回看早期章节时，人物志仍显示后期更新的信息 | 模拟器，生产人物志 store 与 prompt |
| 19 | P2 | 同 UUID 的旧目录挡住正确重导入 TXT 的待恢复流程 | 模拟器，生产扫描、匹配与恢复 |

**验证结果与边界**

环境：Xcode 27.2，iPhone 18 Pro Max / iOS 27.2 Simulator。探针以正确行为为预期，断言失败用于复现现有缺陷；不代表本轮修改引入了回归。最终采用的探针均成功编译并执行，没有把编译错误、前置条件失败或进程崩溃计为业务缺陷。PDF 退出加强探针日志含 SwiftUI“Modifying state during view update”警告；其实际移除 PDFView 的控制断言通过，两条目标行为断言明确失败，报告保留该运行边界。

| 验证 | 结果 | 证据 |
| --- | --- | --- |
| 原有 XCTest 单元测试 | 407 项通过，0 失败 | [Baseline.log](/tmp/nr-code-audit-20261208-88a99bb/Baseline.log:11325) |
| 原有 Swift Testing 测试 | 166 项、17 个套件通过 | [Baseline.log](/tmp/nr-code-audit-20261208-88a99bb/Baseline.log:11801) |
| 原有功能 UI 测试 | 5 项中 4 项通过、1 项失败，未将该失败直接计入本报告 | [基线结果包](/tmp/nr-code-audit-20261208-88a99bb/Baseline.xcresult) |
| 搜索/目录/雷达探针 | 5 项均在目标行为断言失败 | [Review2.log](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:341) |
| 阅读交互探针 | 4 项均在目标行为断言失败，覆盖 3 个问题 | [Review2.log](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:362) |
| TTS、AI、人物志探针 | 3 项均在目标行为断言失败 | [PlaybackTXTVerified.log](/tmp/nr-code-audit-20261208-88a99bb/PlaybackTXTVerified.log:156) |
| OPDS/PDF/CBZ 探针 | 5 项中 OPDS 列表、认证和 PDF 页进度 3 项复现缺陷；CBZ 图片与显式 Basic Auth 2 项对照通过 | [ProviderHosted2.log](/tmp/nr-code-audit-20261208-88a99bb/ProviderHosted2.log:258) |
| TXT 有效自定义目录与 PDF 退出加强复验 | 2 项均复现；TXT 的有效规则与匹配身份前置条件通过；PDF 确认已实际退出后仍无统计且保持常亮 | [FinalBoundaryChecks.log](/tmp/nr-code-audit-20261208-88a99bb/FinalBoundaryChecks.log:255) |
| OPDS 协议兼容 CLI | 描述文档搜索返回 nil；无后缀下载返回 badResponse | [opds-probe.log](/tmp/nr-review2-provider-20261208/opds-probe.log) |

基线结果包按逻辑测试统计为 578 项，577 通过、1 失败。唯一失败为 `FeatureInteractionTests.testPendingTXTRecoveryRetainsMismatchAndEmptyStateInBothAppearances`：等待“待恢复的 TXT 定位”按钮失败，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Baseline.log:12809)。这不足以单独确认某个生产业务缺陷，也不作为第 19 项的复现证据。

**逐项说明**

1. **[P1] 目录重新编号后，旧正文缓存被绑定到新章节。**

   触发：书源在目录头部插入公告，或拆章、合章导致序号变化；已有章节含离线缓存，再刷新目录。

   位置：[Book.swift:303](/Users/a138/Desktop/1/NovelReader/Models/Book.swift:303)，实际优先读取缓存的入口在 [ReaderViewModel.swift:1271](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderViewModel.swift:1271)。

   根因：`mergeOnlineDirectory` 仅按整数 `Chapter.index` 复用旧实体，更新标题和 URL 后仍保留 `cachedContent`、`cachedCommentsJSON` 等旧内容字段。相同序号已经代表另一章节时，旧内容仍被当成新章节的有效缓存。旧实体的字节定位字段也未同步更新。

   实测：原目录为甲、乙两章；插入“新公告”后，标题和 URL 已更新，真实 VM 加载“新公告”却展示甲章独有的正文，索引 1 仍保留乙章正文。探针 `Review2LibraryRadarProbes.testDirectoryRenumberingDoesNotShowThePreviousChaptersCachedBody`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:346)。

   修复方向：按源身份和章节稳定 URL 匹配目录项；身份变化时迁移到正确条目或使正文、评论和位置缓存失效。不能只更新标题/URL。

2. **[P1] 更新雷达的迟到目录响应覆盖换源后的目录。**

   触发：书架更新雷达发出旧源目录请求，请求未返回时切换书源，再收到旧请求响应。

   位置：[BookshelfUpdateRadar.swift:204](/Users/a138/Desktop/1/NovelReader/Views/Bookshelf/BookshelfUpdateRadar.swift:204)，实际覆盖在 [同文件:218](/Users/a138/Desktop/1/NovelReader/Views/Bookshelf/BookshelfUpdateRadar.swift:218)。

   根因：请求捕获旧 `BookDescriptor` 和 provider，完成时只校验批次、请求 UUID、隐私状态和书籍 ID，没有比对当前 `sourceIdentifier`、`bookURL`、`tocURL`。同一本书换源后 ID 不变，旧目录仍能调用 `mergeOnlineDirectory` 并保存。

   实测：新源的两章目录已写入；释放旧源仅有一章的响应后，新目录被替换成“旧源返回的第一章”，其 URL 也回到旧源，第二章被移除。探针 `Review2LibraryRadarProbes.testLateRadarDirectoryCannotReplaceTheNewSourcesDirectory`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:350)。

   修复方向：雷达结果提交校验请求时的完整源身份或源代次，换源时使旧任务失效。此项位于独立的 `BookshelfUpdateRadar` 入口，与上一轮已修复的 `ReaderViewModel` 批量缓存路径不同。

3. **[P1] 更新雷达的迟到预缓存正文污染新源同索引章节。**

   触发：更新雷达已完成旧源目录并开始预缓存最新章；正文请求挂起期间换源，随后旧正文返回。

   位置：[BookshelfUpdateRadar.swift:237](/Users/a138/Desktop/1/NovelReader/Views/Bookshelf/BookshelfUpdateRadar.swift:237)，错误绑定在 [同文件:249](/Users/a138/Desktop/1/NovelReader/Views/Bookshelf/BookshelfUpdateRadar.swift:249)。

   根因：`completeCache` 按 `bookID + chapterIndex` 重新查找当前 Chapter，没有检查源身份、章节 URL 或原 Chapter UUID。换源重建了新的 Chapter，仍会因序号相同收到旧正文。

   实测：新源第二章仍保持新标题，缓存却被写成“只有旧源才有的正文”。探针 `Review2LibraryRadarProbes.testLateRadarPrecacheCannotWriteIntoTheNewSourcesSameIndexChapter`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:354)。

   修复方向：正文提交时同时核对源代次和目标章节稳定身份。第 2 项的目录响应校验不能代替这一步：换源可能发生在目录已接受、正文尚未返回的间隙。

4. **[P2] PDF 滚页不回写页码，退出后保存旧页。**

   触发：打开 PDF 后通过 PDFKit 的纵向滚动改变实际页，再退出阅读器。

   位置：[PDFReaderView.swift:259](/Users/a138/Desktop/1/NovelReader/Views/Reader/PDFReaderView.swift:259)，保存旧绑定的位置在 [同文件:212](/Users/a138/Desktop/1/NovelReader/Views/Reader/PDFReaderView.swift:212)。

   根因：桥接 Coordinator 只处理单击 HUD，没有监听 PDF 页变化，也没有 delegate/notification 回写 `pageIndex`。PDFKit 自己的当前页改变后，SwiftUI 仍持有原来的页码。

   实测：真实 `PDFReaderView` 加载三页 PDF，实际 `PDFView.currentPage` 已到索引 2；移除视图后 `lastReadAt` 已更新，证明保存入口执行，但 `book.currentChapterIndex` 仍为 0。探针 `ProviderBoundaryProbes.testPDFReaderPersistsStalePageAfterActualPDFViewNavigation`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/ProviderHosted2.log:272)。

   修复方向：在 Coordinator 中观察实际页变化并回写绑定，程序化跳页时避免回环；退出和恢复统一使用这份实际页状态。

5. **[P2] PDF 退出漏清理常亮和阅读会话。**

   触发：打开“阅读时屏幕常亮”，保持前台且未播放 TTS，阅读 PDF 超过 5 秒后返回书架。

   位置：[ReaderView.swift:95](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:95)、[外层启动逻辑:102](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:102)、[被 PDF 绕过的清理逻辑:350](/Users/a138/Desktop/1/NovelReader/Views/Reader/ReaderView.swift:350)。

   根因：外层 `onAppear` 对 PDF 同样启动阅读会话、设置 `isIdleTimerDisabled`；对应退出处理却挂在只供非 PDF 使用的 `readerLifecycleStage`。PDF 自身退出只保存页码，没有结束阅读记录或恢复全局 idle timer。各个 Reader 展示入口也没有退出补偿。

   实测：托管真实 `ReaderView(localPDF)`，确认 PDF 已显示、常亮开启；等待 6 秒后移除 PDF，并确认 PDFView 已实际消失。此时 ReadingSession 数量为 0，预期 1；idle timer 仍为 true，预期 false。探针 `PDFOuterLifecycleProbe.testClosingPDFReaderRestoresIdleTimer`，见 [加强复验日志](/tmp/nr-code-audit-20261208-88a99bb/FinalBoundaryChecks.log:267)。

   修复方向：将各阅读格式共用的会话和常亮清理放到共同外层生命周期。切后台、隐私锁等状态变化可能提前落库，因此此结论限定为上述持续前台退出路径。

6. **[P2] AI 普通 JSON 回退成功后，答案没有进入气泡及后续历史。**

   触发：流式请求没有可用 SSE 内容，服务按既定逻辑改用普通 JSON 请求，后者成功返回完整答案。

   位置：[AIReadingCompanionService.swift:993](/Users/a138/Desktop/1/NovelReader/Providers/AIReadingCompanionService.swift:993)、[AICompanionRequestState.swift:66](/Users/a138/Desktop/1/NovelReader/Providers/AICompanionRequestState.swift:66)。

   根因：buffered 回退只返回完整字符串，没有调用 `onDelta`；状态层只结束当前空 assistant turn，并设置 `resultText`。实际 sheet 渲染与下一次请求读取的都是 `conversation`，没有把返回值补入会话的路径。

   实测：两次网络调用均按回退预期发生，`resultText` 为“缓冲回退的完整答案”，loading 正常结束且无错误；最后一个回答气泡仍为空，后续 requestMessages 仅包含用户问题。探针 `AuditReview2PlaybackProbes.testBufferedFallbackPublishesTheAnswerIntoTheConversation`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/PlaybackTXTVerified.log:157)。

   修复方向：buffered 回退成功时一次性发送完整 delta，或在请求状态收尾时用完整答案结算 assistant turn，并避免与已收到的流式内容重复。

7. **[P2] OPDS 账号密码没有用于受保护书库的请求。**

   触发：新增需要 Basic Auth 的 HTTPS OPDS 书库，填写正确的用户名和密码后打开目录或下载。

   位置：[OPDSBrowserView.swift:179](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:179)、[下载入口:189](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:189)、[凭据保存:377](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:377)。

   根因：浏览和下载均未把凭据传给 `OPDSClient`；用户名没有持久化，新书库密码使用单独随机生成的 Keychain account，又与随后创建的 catalog ID 脱节。代码中也没有 OPDS 凭据读取或统一认证注入来补偿。

   实测：真实 `UIHostingController(OPDSBrowserView)` 发出的请求没有 Authorization；显式向同一生产客户端传入用户名/密码的 Basic Auth 对照通过。探针 `ProviderBoundaryProbes.testOPDSBrowserRequestOmitsCredentialsForCatalogMarkedHasCredentials`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/ProviderHosted2.log:262)。

   修复方向：先生成稳定 catalog ID，按该 ID 保存用户名及密码，浏览和下载均读取并传递凭据，继续遵守现有 HTTPS 限制。

8. **[P2] 新增 OPDS 书库后，当前书库列表不刷新。**

   触发：首次打开私有书库列表，添加并保存一个 OPDS 书库，返回仍挂载的列表。

   位置：[OPDSBrowserView.swift:213](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:213)、[空保存回调:284](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:284)、[编辑器独立 store:295](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:295)。

   根因：列表与编辑器各持有独立 `OPDSCatalogStore`，store 仅在初始化读 UserDefaults；编辑器保存后的 `onSave` 是空闭包，原列表无重载路径。此外，ObservableObject 以 `@State` 持有，也没有正确订阅其发布的变更。

   实测：用两个生产 store 实例模拟列表与编辑器各自持有状态，保存后 `list=0, editor=1, reopened=1`；列表持有的实例仍为空，新建 store 才能读到结果。当前列表不会更新的 UI 影响由独立实例、空回调及无重载路径静态确认；该项未直接托管列表或操作编辑器 UI。探针 `ProviderBoundaryProbes.testOPDSListStoreDoesNotRefreshAfterEditorStorePersistsCatalog`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/ProviderHosted2.log:269)。

   修复方向：由列表持有并观察唯一 store，把它交给编辑器，或在保存回调中显式重载父列表。

9. **[P2] OPDS 将 OpenSearch 描述文档误当搜索模板。**

   触发：正常书库返回 `rel=search`、`type=application/opensearchdescription+xml`、`href=search.xml` 的链接。

   位置：[OPDSCatalogStore.swift:108](/Users/a138/Desktop/1/NovelReader/Providers/OPDSCatalogStore.swift:108)、[搜索模板检查:170](/Users/a138/Desktop/1/NovelReader/Providers/OPDSCatalogStore.swift:170)、[UI 搜索入口:97](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:97)。

   根因：解析器将描述文档 href 直接保存为 `searchTemplate`，随后要求 href 自己包含 `{searchTerms}`。OPDS 1.2 §6 的这种链接指向 OpenSearch 描述文档，真正的搜索模板在文档内的 Url 元素中。生产代码没有获取和解析该文档的步骤。

   实测：用生产解析器与规则函数处理官方规范同型链接，输出 `search template=search.xml, built=nil`；界面会显示搜索框，却总是提示没有可用模板。见 [CLI 输出](/tmp/nr-review2-provider-20261208/opds-probe.log)。此项没有声称完成真实远端 OPDS 服务的 UI 验收。

   修复方向：获取 OpenSearch description，选择返回 OPDS acquisition feed 的模板，再填入搜索参数；保持描述文档 URL 和最终模板两个概念明确。协议参考见文末。

10. **[P2] Calibre-Web 无扩展名下载地址被请求前拒绝。**

    触发：OPDS acquisition link 使用 Calibre-Web 的正常 `/opds/download/<book_id>/<book_format>/` 路由，以 `type=application/epub+zip` 等媒体类型表示格式，URL 不带 `.epub` 后缀。

    位置：[OPDSClient.swift:101](/Users/a138/Desktop/1/NovelReader/Providers/OPDSClient.swift:101)，实际传入链接在 [OPDSBrowserView.swift:155](/Users/a138/Desktop/1/NovelReader/Views/Settings/OPDSBrowserView.swift:155)。

    根因：客户端在 HTTP 请求前强制检查 URL.pathExtension，忽略 acquisition link 的 mediaType。浏览器原样传入 URL；第 193 行补扩展名只作用于下载成功后的临时文件，无法抵消这个提前拒绝。

    实测：生产函数对 `/opds/download/42/epub` 返回 `badResponse`，没有发起 HTTP；官方 Calibre-Web 源码与 feed 模板均采用这种无文件后缀的路由。见 [CLI 输出](/tmp/nr-review2-provider-20261208/opds-probe.log)、[官方实现本地副本](/tmp/nr-review2-provider-20261208/calibre-opds.py:440)、[feed 模板](/tmp/nr-review2-provider-20261208/calibre-opds.xml:121)。

    修复方向：把 acquisition link 的媒体类型传入下载流程，结合响应 Content-Type/Content-Disposition 确认受支持的导入格式；多格式条目先选择可支持的链接。

11. **[P2] 同章多个正文搜索结果生成相同 ID。**

    触发：同一章的关键词出现多次，各命中离片段左边界超过 36 个 UTF-16 单元。

    位置：[LocalLibrarySearchService.swift:37](/Users/a138/Desktop/1/NovelReader/Providers/LocalLibrarySearchService.swift:37)、[正文结果构造:87](/Users/a138/Desktop/1/NovelReader/Providers/LocalLibrarySearchCoordinator.swift:87)、[ForEach 入口:306](/Users/a138/Desktop/1/NovelReader/Views/Discover/SourceSearchView.swift:306)。

    根因：默认 ID 由 kind/bookID/chapterIndex/paragraphIndex/highlightRange.lowerBound 组成；正文 paragraphIndex 固定为 0，而 highlightRange 是相对于截断片段的范围。不同原文命中的高亮起点往往同为 37，导致相同 ID。

    实测：搜索返回三段不同片段、共 3 个命中，ID 去重后只有 1 个。`ForEach(localHits)` 因而收到重复身份，可能丢行、复用错行或更新内容异常。探针 `Review2LibraryRadarProbes.testRepeatedBodyMatchesHaveDistinctHitIDs`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:357)。

    修复方向：ID 使用原文章节内的绝对命中范围或独立稳定身份，不能使用 snippet 内相对偏移。

12. **[P2] 跨书搜索点击结果丢失正文/段落定位。**

    触发：搜索长章节后部的唯一词，点击正文命中；或点击某段笔记、书签的搜索结果。

    位置：[LocalLibrarySearchCoordinator.swift:91](/Users/a138/Desktop/1/NovelReader/Providers/LocalLibrarySearchCoordinator.swift:91)、[MainTabView.swift:131](/Users/a138/Desktop/1/NovelReader/App/MainTabView.swift:131)、[Reader 创建入口:242](/Users/a138/Desktop/1/NovelReader/App/MainTabView.swift:242)。

    根因：正文与书签结果固定使用 paragraphIndex 0。笔记虽携带真实段落索引，MainTabView 的 onOpenLocalBook 闭包仍直接忽略第三个参数；LocalSearchTarget 只保存书和章节，创建 Reader 时也只传 jumpToChapterIndex。正文绝对命中偏移没有被保存或传递。

    证据：从 [结果按钮:321](/Users/a138/Desktop/1/NovelReader/Views/Discover/SourceSearchView.swift:321) 到 MainTabView、LocalSearchTarget 再到 ReaderView 的完整链路没有传递命中锚点，故只能打开对应章节，不能定位该命中。这是静态确认项，没有声称执行完整 UI 点击探针。

    修复方向：统一传递包含书籍、章节稳定身份和字符/段落偏移的目标，复用 Reader 现有搜索定位机制，正文、书签和笔记都保留各自锚点。

13. **[P2] Unicode 折叠后的搜索偏移错误套用原文。**

    触发：正文在命中前含组合音标等折叠后 UTF-16 长度发生变化的字符。

    位置：[LocalLibrarySearchService.swift:65](/Users/a138/Desktop/1/NovelReader/Providers/LocalLibrarySearchService.swift:65)。

    根因：代码从 foldedText 计算 UTF-16 偏移，直接用于原始 text。case/diacritic folding 并不总保持 UTF-16 长度，注释中的长度假设不成立。

    实测：`Cafe\u{301} 后面目标。` 搜索“目标”，返回范围从原文截取的是“面目”，片段高亮也同样错误。探针 `Review2LibraryRadarProbes.testDiacriticInsensitiveSearchReturnsOriginalStringOffsets`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:342)。

    修复方向：直接在原字符串上进行大小写/音标不敏感搜索并使用其原文 range，或在折叠时维护准确的原文索引映射。

14. **[P2] 九宫格“无动作”仍会呼出菜单或翻页。**

    触发：将中央格设为“无动作”后点击正文；左右格设为“无动作”时，点击落入旧 30%/70% 分区的位置仍会翻页。“上下翻页”预设本身也包含无动作格。

    位置：[TapZoneActions.swift:26](/Users/a138/Desktop/1/NovelReader/App/TapZoneActions.swift:26)、[InteractiveReaderPageController.swift:502](/Users/a138/Desktop/1/NovelReader/ReaderEngine/InteractiveReaderPageController.swift:502)、[ReaderPageViewController.swift:1914](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderPageViewController.swift:1914)。

    根因：`.none` 的 perform 返回 false；两个控制器只有返回 true 才结束处理，于是继续进入旧的 30%/70% 点击区域逻辑。

    实测：自定义和原生两个生产 handleTap 入口，中央格为无动作时 HUD 调用次数均为 1，预期 0。探针 `Review2ReaderInteractionProbes.testCustomNoneZoneMustNotOpenTheMenu` 和 `testNativeNoneZoneMustNotOpenTheMenu`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:363)。

    修复方向：命中网格即消费点击，包括 `.none`；只在没有网格命中时执行兼容逻辑。只测试 perform 的布尔返回值不足以覆盖控制器 fallback。

15. **[P2] 原生翻页动画期间绕过九宫格配置。**

    触发：使用原生平移或仿真模式，把右中格设为“上一页”；从第 0 页触发下一页动画，动画尚未完成时再次点击右中格。

    位置：[ReaderPageViewController.swift:1885](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderPageViewController.swift:1885)。

    根因：isTransitioning 分支提前按旧横坐标阈值设置 queuedTapDirection 后返回，九宫格解析在后面的 1903 行，根本没有执行。非翻页动作也可能被忽略或错误排队成翻页。

    实测：平移模式中，配置为 previousPage 的第二次点击被排队为 forward，最终从第 0 页到第 2 页，预期回到第 0 页。探针 `Review2ReaderInteractionProbes.testNativeTapDuringAnimationMustUseItsConfiguredDirection`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:369)。仿真模式使用同一提前返回分支，影响由静态链路确认，没有单独重复执行该模式；代码上，其他非翻页动作也会被该分支绕过。

    修复方向：静止与动画状态统一解析 TapZoneAction，明确队列只接收已解析的翻页动作，其他动作按产品规则执行或忽略。此项与第 14 项是独立分支，修复一个不会自动修复另一个。

16. **[P2] 双击补充平面汉字会选中前一个不相关词。**

    触发：正文包含 `A 𠮷野家`，双击 `𠮷` 起始位置。

    位置：[ReaderTextSelection.swift:46](/Users/a138/Desktop/1/NovelReader/ReaderEngine/ReaderTextSelection.swift:46)。

    根因：UTF-16 到 Unicode scalar 的映射循环尚未包含双单元字符时就停止，随后统一 scalarIndex - 1，使高代理单元对应的起点回退到前一个 scalar。向左扩展词边界后选中了 Latin 字符。

    实测：生产 CoreText 命中返回 index 2，resolver 得到 `A`，预期 `𠮷野家`。探针经真实 `ReaderPageContentViewController.characterIndex(at:)` 取得索引，排除了不可达索引的反证。`Review2ReaderInteractionProbes.testSupplementaryHanCharacterUsesTheTappedWordThroughProductionHitTest`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/Review2.log:374)。

    修复方向：一个 scalar 所覆盖的任意 UTF-16 单元都映射到该 scalar，明确起点和边界规则，避免统一减一。错误选择随后也会影响复制、词典和 AI 解释。

17. **[P2] 独立成段的引号对白使用旁白声线。**

    触发：开启双声线，旁白和对白使用不同音色，朗读只有 `「整段都是对白。」` 的段落。

    位置：[TTSDialogueSplitter.swift:40](/Users/a138/Desktop/1/NovelReader/ReaderEngine/TTSDialogueSplitter.swift:40)、[TTSPlayer.swift:1100](/Users/a138/Desktop/1/NovelReader/ReaderEngine/TTSPlayer.swift:1100)。

    根因：splitter 已识别唯一对白 segment，但 segments.count > 1 条件把它转为 nil；播放器据此将整段建立为 narration。预取路径也使用同一 splitter，没有补偿。

    实测：生产合成调用捕获到 `narration-voice`，预期 `dialogue-voice`。探针 `AuditReview2PlaybackProbes.testStandaloneQuotedParagraphUsesTheDialogueVoice`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/PlaybackTXTVerified.log:165)。

    修复方向：唯一 segment 为 dialogue 时保留其角色；无对白的段落继续保留普通旁白路径。结论针对支持双声线的引擎，不包括明确不支持此能力的 customHTTP。

18. **[P2] 回看早期章节时，人物志仍显示后期更新的信息。**

    触发：第 2 章整理某人物，第 40 章再次整理并加入后期身份和别名，返回第 2 章打开人物志。

    位置：[BookCharacterStore.swift:43](/Users/a138/Desktop/1/NovelReader/Providers/BookCharacterStore.swift:43)、[查询过滤:82](/Users/a138/Desktop/1/NovelReader/Providers/BookCharacterStore.swift:82)、[显示与 prompt 入口:554](/Users/a138/Desktop/1/NovelReader/Views/Reader/AIReadingCompanionSheet.swift:554)。

    根因：更新直接覆盖共享 entry.summary 并累计别名，却只按 firstSeenChapterIndex 过滤。人物最初出现得早，就会带着最新的后期摘要和别名进入早期章节视图与提取 prompt；没有可查询的历史版本。

    实测：返回第 2 章后仍含第 40 章“幕后真凶”“黑衣主谋”，早期提取 prompt 也包含这些内容。探针 `AuditReview2PlaybackProbes.testLaterCharacterDetailsAreHiddenWhenReturningToAnEarlierChapter`，见 [日志](/tmp/nr-code-audit-20261208-88a99bb/PlaybackTXTVerified.log:161)。

    修复方向：按章节保存可查询的摘要与别名版本，查询时应用当前阅读章节上限。此项是回看早期章节时违反代码承诺的防剧透边界；不宣称它会让从未读过后文的用户首次获得结局信息。

19. **[P2] 同 UUID 的旧目录挡住正确重导入 TXT 的待恢复流程。**

    触发：备份原 TXT 的两章目录；旧书用有效自定义规则 `^第一章` 重建成一章。恢复时因目录身份不符进入待恢复队列。用户按提示重新导入原 TXT，得到新 UUID 和完全匹配的自动目录，再尝试恢复。

    位置：[WebDAVSyncService.swift:764](/Users/a138/Desktop/1/NovelReader/Providers/WebDAVSyncService.swift:764)、[恢复身份检查:821](/Users/a138/Desktop/1/NovelReader/Providers/WebDAVSyncService.swift:821)、[待恢复重试:62](/Users/a138/Desktop/1/NovelReader/Views/Settings/PendingTXTRecoveryView.swift:62)。

    根因：matchingRestoreBook 无条件优先返回同 UUID 的旧书，不考虑其 TXT 目录身份已经不匹配；唯一完全匹配的新导入书没有机会被选中。待恢复重试调用同一匹配函数，又在后续安全检查中失败。生产导入默认创建新 UUID，书架保存没有去重，因此两本记录共存可达。

    实测：加强探针使用真实 scanner 产生有效的一章自定义目录，并确认新导入书身份与备份完全一致；匹配仍选旧 UUID，新书进度保持 0 而非章节 1/偏移 4，待恢复记录仍为 1。探针 `AuditReview2TXTIdentityProbes.testReimportedExactDirectoryCanRecoverEvenIfOldUUIDHasAnotherDirectory`，见 [最终复验](/tmp/nr-code-audit-20261208-88a99bb/FinalBoundaryChecks.log:255)。

    修复方向：同 UUID 目标不满足 TXT 身份时继续查找唯一完全匹配项，或提供明确的安全目标选择。不要放宽身份检查并强行把定位写入错误旧目录。此项确认的是恢复阻塞，未证明原数据丢失。

**已排除、未计入与后续边界**

- CBZ 本地 file URL 通过生产 MangaImageCache 加载图片的对照已通过，不报告图片无法加载。
- 上一轮的 WebDAV 快照交错、ReaderViewModel 旧源批量缓存、旧章朗读、零起点音频分段、末集片尾输出和段落高亮缓存等已有修复与回归测试，本轮没有直接重复列出。第 2、3 项是独立更新雷达入口的保护缺口。
- 选词后翻页残留 Dock、摘录段落归属、自定义深色热区切换等候选尚未补齐足够运行证据，本报告不将其列为已确认缺陷。
- 没有执行真机、真实外网书源、真实 OPDS 私有服务、真实 WebDAV 服务的完整端到端验收；受控 provider/URLProtocol 用于固定异步顺序和观察实际生产请求。
- 没有实施修复，因此现有绿色测试与本轮复现失败探针不能作为修复完成证明。后续可把对应探针转为永久回归测试，逐项修复并验证。

**探针与协议参考**

运行探针源文件：[搜索与雷达](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/Review2LibraryRadarProbes.swift)、[阅读交互](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/Review2ReaderInteractionProbes.swift)、[听书与 AI](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/Review2PlaybackProbes.swift)、[TXT 恢复](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/Review2TXTIdentityProbes.swift)、[OPDS/PDF/CBZ](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/ProviderBoundaryProbes.swift)、[PDF 外层生命周期](/tmp/nr-code-audit-20261208-88a99bb/NovelReaderTests/PDFOuterLifecycleProbe.swift)。这些临时文件仅用于复现，关键输出已写入本文。

OPDS 1.2 官方规范 §6 Catalog Search：`https://specs.opds.io/opds-1.2`。本轮核对其 OpenSearch Description 链接说明，及描述文档中的 OPDS URL 模板要求；本地材料为 [opds-1.2.html](/tmp/nr-review2-provider-20261208/opds-1.2.html)。

Calibre-Web 官方实现：`https://github.com/janeczku/calibre-web/blob/master/cps/opds.py`，本轮核对 `opds_download_link` 的 `/opds/download/<book_id>/<book_format>/` 路由；本地 feed acquisition 样例为 [calibre-opds.xml](/tmp/nr-review2-provider-20261208/calibre-opds.xml:121)。以上外部参考于 2026-12-08 核对；报告结论仍以本文所列项目基线和生产调用链为准。
