# 已批准的缺陷修复计划与续接记录

工作目录：`/Users/a138/orca/workspaces/1/arapaima-fix`；分支：`hjz101/bugfix-impl`；基线：`c4447ab`。
本文件恢复 2026-12-06 会话中已批准的计划，源码和 Git 状态优先于历史报告。

## Global Constraints

- 所有改动留在隔离分支；每个逻辑完整的批次验证后提交，不合并、不推送。
- 最小实现，通用能力先参考成熟方案，复用现有依赖。
- 不确认的诊断先复现；不把限流或超时等待宣称为可终止 JavaScriptCore 死循环。
- 不使用 Apple 私有 API。`%%` 没有已确认语义，暂不实现。
- UI 颜色取自 `AppSkinPalette`，标题与书名用 `.bookSerif`，数字用等宽字体；复用书房组件。
- UI 改动需检查暖亚麻、胡桃木两种外观。
- 测试使用正常签名；保留并检查 ChapterCommentsTests 的 3000 章基准。
- 主代理加子代理不超过 7 个；续接阶段并发上限为 4 个。

## 已有提交（续接时仍须核对覆盖）

| 批次 | 范围 | 提交 |
| --- | --- | --- |
| 1 | timeFormat 数值、分页上限提示、字体重复导入、导出临时文件 | ef5f249 |
| 2 | Bearer 同源、WebDAV HTTPS/ETag、AI 错误脱敏 | 1f8939f |
| 3 | 主题解码容错、数值范围、编辑器持久化与竞态、预览配色 | 82c5ee2 |
| 4 | 章节失败回滚、坐标归一、分页转场、高亮、排版防抖、段评刷新 | 777eefe |
| 5 | 音频独立进度、会话恢复、试听、取消、暂停、统计 | c338394 |
| 6 | JS 并发、浏览器等待、JSONPath 插值 | 066b52b |
| 7 | Cookie 书源隔离与元数据 | 4c473eb |

## Task 8: Wi-Fi 传书与本地导入

范围：P0-5、P0-8、P1-16/17/18 和 Wi-Fi 资源上限。

- 接续已有 WiFiTransferServer.swift 未提交改动；其异步连接计数的 defer 立即减回，必须改为按真实连接生命周期计数。
- 每次启动生成随机 token，地址和上传页 fetch 同步带 token；缺失/错误 token 的 GET、POST 返回 401，不写文件、不触发导入。
- 校验 Host/Origin，拒绝跨站与 DNS rebinding 请求；不添加通配 CORS。
- 活跃连接最多 8 个；接收超时 30 秒；头部大小有界；80 MB 上传上限；拒绝无效/重复 Content-Length、chunked、截断请求，不能导入空文件或半截正文。
- 端口占用的异步 failed 路径能够回退随机端口；stop 取消已接收连接。
- 上传写入唯一目录，文件名保留原始 basename，所有成功失败路径清理目录。Wi-Fi 导入 JSON 书源默认禁用并在回执说明。
- TXT：先用可靠的系统编码提示区分 Big5/GB18030，保留回退；UTF-16 BOM 不进正文；分章空白不可跨行，正文“第五章高校联赛即将开始”不能误切，“第五章 决赛”可以。
- EPUB：ZIPFoundation 预检条目数、单文件、总大小和压缩比，解压失败清理；对路径做沙箱边界检查，导航链接相对 nav/NCX 自身文档解析，container full-path 与 href 处理百分号编码。
- 在现有 WiFiTransferServerTests、LocalTXTProviderTests、LocalEPUBProviderTests 中补真实回归测试，先确认失败再改实现；全量正常签名测试通过后提交该批。

## Task 9: 缓存、异步任务与设置数据

范围：A8–A10、A14/A15、P1-13/19/20、订阅与 Keychain 缺陷。

- 漫画图磁盘读取和图像解码移出 MainActor；缓存键含有效 headers；磁盘缓存有容量淘汰。
- 视频和漫画切集有代次保护，旧任务/旧播放 item 回调不能覆盖新状态或持久化旧进度。
- 缓存已解析书源，rawJSON 变化时失效；发现页 body 不重复 JSON 解码。
- 封面共享下载按调用者生命周期取消，最后一个调用者离开时取消 URLSession；磁盘缓存有上限，淘汰不能误删进行中的结果。
- 音频缓存取消、去重表生命周期和 LRU 若前批未覆盖，在本批补齐。
- 书房壁纸复用 ThemeAssetStore 的缓存模糊图。
- AI sheet 关闭或重新请求取消旧任务，取消不得显示为接口错误或写回已离开的状态。
- Widget 随阅读进度/最近阅读更新快照。
- 隐私锁门禁覆盖深链与文件导入；锁住时保留必要待处理操作，解锁后再执行。
- Keychain 写入防抖，状态码可观察，错误不可冒充“未设置”；不可日志泄露密钥。
- 订阅历史重复 sourceURL 不崩溃，刷新保留用户手改 rawJSON/enabled。
- 添加覆盖真实取消、乱序完成、缓存淘汰和数据保护的必要回归测试；验证并提交。

### Task 9C-1 — Keychain 状态与编辑防抖（2026-12-06）

- 读取区分缺失、有效值与 OSStatus 错误（含损坏 UTF-8/类型）；写入先 Update，仅不存在才 Add，清空 Delete，失败保留已有凭据。错误只带操作与状态码，不含账号、值或请求内容。
- 设置页即时保留内存输入，按账号 450ms 合并编辑；提交、离开和后台 flush。状态可见并可显式重试；删除 AI 配置先撤销 pending，失败保留配置以便重试。程序性 Legado 登录同步保存并保证读你所写，不等待主线程防抖。
- AI、WebDAV、Custom API、OpenAI TTS 与 Legado JS 请求在读取失败时给真实凭据错误；旧凭据迁移仅在目标确认不存在时进行。
- 实际源码受控 RED：旧实现 Update 失败路径为 Delete→Add、丢失旧值；修复后仅 Update 且保留旧值。日志 `/tmp/nr-task9c-keychain-red.log`、`/tmp/nr-task9c-keychain-green.log`，不操作真实钥匙串。
- 正常签名定向验证 48 项 XCTest 全部通过：Keychain 12、AI 网络 3、Legado 33。日志 `/tmp/nr-task9c-keychain-focused.log`；结果 `/tmp/nr-dd-b7/Logs/Test/Test-NovelReader-2026.12.06_14-35-42-+0800.xcresult`。新增状态提示沿用 AppSkinPalette；双模式渲染留待 Task 9C 集成验证，不把本轮自动回归当作视觉验收。

### Task 9C-2 — AI 请求取消与配置归属（2026-12-06）

- sheet 以请求代次持有并取消真实 Task；关闭、替换或取消后的成功、错误和 finalizer 均不能写回新请求状态，CancellationError/URLError.cancelled 不显示接口错误。
- 点击时快照原配置、密钥、指令和问题上下文。Responses fallback 只在原配置与密钥仍未改变时更新原 profile，不修改后来选中的配置；网络返回、fallback 和自动写回前检查取消。
- 章节上下文仅生成有效的已读索引；空书、负索引和过期索引退回当前正文，不再构造反向闭区间。
- 正常签名 baseline RED 确认切换配置及原配置被编辑后的错误协议写回（3 项测试中 2 项失败、3 个断言）；日志 `/tmp/nr-task9c-ai-red.log`。原上下文循环源码探针以 stale index 触发 range fatal error（exit 133），日志 `/tmp/nr-task9c-context-red.log`。
- 正常签名 GREEN：AI 生命周期 9、现有 AI 网络 3、Keychain 12，共 24 项 XCTest、0 失败（exit 0）。日志 `/tmp/nr-task9c-ai-green.log`；结果 `/tmp/nr-dd-b7/Logs/Test/Test-NovelReader-2026.12.06_15-00-14-+0800.xcresult`。本轮未改 AI 界面布局。

## Task 10: 规则导入、定时主题与视觉验收

范围：B5、P1-21、竖排规则性能、阅读器日夜 HUD 和原报告列出的视觉红线。

- 净化规则重复导入去重，同一批 JSON 内重复也去重；保留现有规则顺序和用户修改。
- 净化规则和原报告涉及的裸列表复用 studyCanvas/studyCard，保留滑动删除与现有交互。
- 去除报告所列 WiFiTransferView、SettingsView、InBookSearchSheet、BookCardView、ReaderView、DiscoverView、VideoPlayerView、QuoteCardSheet 的裸系统色/固定颜色，使用现有 palette 或在 AppSkinPalette 集中定义语义颜色。
- 前台定时跨日夜边界自动切换，后台停止计时，回前台校准；阅读器 HUD 与正文采用一致的有效外观。
- 竖排正文高亮/对话规则预编译和预计算，避免每个段落每次 body/TTS tick 重新编译正则与全文匹配。
- ReaderView 换书是否复用须核实；确认有缺口再补 task 身份重置。
- UI 完成后验收暖亚麻/胡桃木、主题编辑器日/夜预览及规则删除；全量测试和构建通过后提交。

## Task 11: 条件项与前序缺口核实

- iPad 分享 popover 锚点与音量键翻页只在能复现缺陷后修改；没有真机证据的硬件项明确保留。
- 核对批次 1–7 对所有诊断的实际覆盖，包括 JS 执行预算、Cookie 启用开关及元数据、规则分隔符和替换语义、TTS 试听/中断/取消、阅读时长与分页截断。
- 可在公开 iOS API 下完成的缺口补测试、修复、单独逻辑提交；无法可靠终止的纯 JS 死循环如实记录残留，不虚报已解决。
- 最终整体审查与全量测试，记录各项已修复/不成立/待设备验证/仍有限制。

## Task 12: 补齐 Legado 安全边界与规则解析

这是 Task 11 复核确认的 F1/F2/F3/F13，对原批次 6/7 的纠正，不重做已正确的数值钳制等功能。

- 依据 `.superpowers/sdd/BUGFIX_PLAN/prior-audit.md` 的具体证据修复重复获取信号量死锁，统一 async/sync/复用 session 的执行入口；使用固定数量 worker 或有界队列，等待不无限增开 GCD 线程。
- 加入可取消排队、总 deadline 和原生网络/浏览器等待剩余预算；不使用私有 API，不声称可以抢占任意纯 CPU JS。
- JSONPath 插值覆盖裸表达式和双引号/单引号/反引号字符串，远端数据不能成为源码；保留原规则数值、boolean、容器语义，控制字符与模板插值安全。
- 所有 Provider 和 JS 请求显式传 source identity 与 enabledCookieJar；请求关闭系统共享 Cookie 自动处理；结构化 Cookie 以书源隔离，HttpOnly 可请求不可 JS 读取，并正确匹配 host/Domain/Path/Secure/过期删除。
- WebView 数据按书源隔离，只同步该书源 Cookie；浏览器 completion/cancel/finish 全部带请求 ID，迟到回调不得结束新请求。
- 规则逻辑分隔符仅在有效顶层识别，保留正则/选择器/谓词字符串与替换内容中的分隔符；`##` 替换完整尾部保留；修正替换模板美元符号语义。`%%` 保持未实现并说明。
- 有限并发脚本、排队取消、带引号的注入样例、真实网络隔离/禁用开关/Cookie 元数据、浏览器 A/B 乱序、规则文法均有回归测试；不在 XCTest 里执行不可终止死循环。
- 保留 3000 章与复用 jsLib 性能基准；全量正常签名测试通过后按逻辑分 commit。

### Task 12 实现与验证（2026-12-06）

- 所有 JSContext 初始化、动态 header、同步/异步执行与复用 session 共用固定 4 条串行 worker；嵌套调用继承当前 worker 和执行预算，排队不阻塞额外的 admission 线程。异步调用的 deadline 包含排队、库初始化和原生桥等待；取消/过期的排队任务不会运行脚本。
- 原生 URLSession 等待和浏览器等待使用剩余预算；取消/超时取消底层网络任务或对应请求 ID 的浏览器。非 await 浏览器在调用和 MainActor 展示前均检查预算；A 的迟到完成、取消和重复回调不能结束 B。
- JSONPath 远端值先编码进唯一数据表，裸表达式保留 number/boolean/数组/对象语义，双引号、单引号及模板字符串通过固定表读取安全拼接；注释、模板表达式和字符串成员访问有回归。正则字面量里的 JSONPath 插值会安全报错，需改用 `RegExp({{...}})`。
- Cookie v3 按书源保存 host-only/Domain/编码后的 Path/Secure/HttpOnly/过期属性。HttpOnly 只进入请求和隔离的 WebView，不进入 JS；脚本不能覆盖或删除现有 HttpOnly Cookie。禁用 jar 时不自动读取或捕获 Cookie，显式配置的 Cookie 仍可发送，但只随同源重定向保留。每次 WebView 展示使用新的非持久数据存储，仅导入和同步该书源 jar。
- `||`/`&&` 仅在引号和括号之外分割；正则替换保留完整尾部（含 `&&`/`||`/`##`），修正捕获组、`$$` 和字面美元符号处理。`%%` 仍未实现。
- 正常签名定向测试：33 项 XCTest + 9 项 Swift Testing 全部通过。3000 章基准 0.086 秒（要求 <3 秒），50 本/32KB jsLib 基准 0.026 秒（要求 <2 秒）。日志：`/tmp/nr-task12-boundaries-green.log`。
- 完整正常签名单测（不使用 `only-testing`）：69 项 XCTest + 54 项 Swift Testing 全部通过，退出码 0。3000 章 0.082 秒，50 本/32KB jsLib 0.027 秒；日志：`/tmp/nr-task12-full.log`，结果：`/tmp/nr-dd-b7/Logs/Test/Test-NovelReader-2026.12.06_14-14-02-+0800.xcresult`。
- 兼容性与剩余限制：旧版扁平 Cookie 已丢失安全元数据，不能安全迁移，因此 v3 不读取旧 jar，已有登录可能需要重新验证。公开 JSC API 不能抢占任意纯 CPU 脚本；调用方超时/取消返回不等于 JSC 已终止，该脚本仍可能占用一条 worker。若四条 worker 都被此类脚本占用，后续调用仍会按 deadline 返回，但无法继续执行；没有使用私有 API，也没有在测试中运行无限循环。

## Task 13: 补齐播放、试听与时长状态

原 Task 5 的 F4/F5/F6。依据 prior-audit.md 定位，不编辑 Task 9A 的缓存实现。

- 使用独立试听 synthesizer；试听开始暂停主输出，结束/失败/取消统一恢复原播放意图，主段落不移动，不重叠出声，试听代次失效；试听独占激活的会话完成后释放。
- 音频类别/激活失败可等待并上报，成功后才能恢复播放；重复 ended、无 shouldResume 不继承旧恢复意图。
- 文本与流音频加载不清除用户暂停意图；取消/切章代次与旧 item 回调隔离。
- Edge WebSocket 通过取消 handler 关闭 stalled send/receive，取消/超时不被包装后重试；仅确认有效时钟纠偏后重试一次，取消不能返回部分音频。
- 阅读与听书区间只记一次；实际输出开始后才记听书，切书前结算旧书。按本地午夜拆分，重复 flush/disappear 幂等，保留 5s/15s 阈值和 6h 限制。
- 旧有声书秒数迁移须辨认旧数据并只迁移一次，不能拿已知文本字符偏移当秒数。
- 测试可控异步加载/激活失败、主试听状态、取消和跨午夜/切书归属；真实来电/硬件项明确保留设备验收。正常签名验证后提交。

## Task 14: 补齐阅读、主题持久化与远端版本保护

原 Task 1–4 的 F8/F9/F10/F11/F12。

- 章节成功提交前不污染已展示的章节/标题/分页/进度；A→B pending→C failed→B late 保留完整 A。搜索仅加载成功才跳，定位以正文段落/同段 occurrence 为锚，排除标题/评论，替换后消失时有段落 fallback。
- 分页保护到达时尾文仍可访问，不能只有无人读取的 isTruncated；保留数值/进度保护。
- packs.json 快速解码失败时逐包恢复正常记录并保留原件备份；错误数据不可静默覆盖。主题草稿仅预览，完成/退出一次提交，所有图像导入遇还原/退出取消或失效，过期资产清理；themeSafeInt 在 Double 范围内先钳制。
- WebDAV 保存上次所基于的远端验证版本，遇较新远端或无验证器不可自动覆盖；404 首次创建 If-None-Match:*，GET 错误不 PUT；明确手动备份语义，恢复不覆盖本地已修改书源。
- AI 错误完整脱敏后再截短，fallback 使用内部状态而非展示字符串；书籍同名导出唯一文件及分享关闭清理。
- 每个逻辑改动有必要回归测试和验证，分阅读/主题/同步逻辑 commit，UI 交给最终双模式验收。

## Task 14 — 主题恢复与编辑会话补全（2026-12-06）

- 数组解码失败时逐包恢复；覆盖前验证原始 bytes 的唯一恢复备份。备份/存储失败不提交内存状态；未恢复包的绑定与资产保留，工坊显示警告。
- 编辑会话持有本地草稿和新导入资产，仅完成/真正退出保存；父导航与 sheet 负责结束会话，进入全屏预览不触发保存。失败保留草稿并给错误，取消/还原失效迟到导图。
- duplicatePack 报告真实保存失败，恢复与导入失败仅清自己新建的素材；WebDAV 不能把未落盘的主题恢复当成功。
- 正常签名验证：/tmp/nr-state-theme-render-green.log，27 XCTest + 11 Swift Testing，exit 0。渲染夹具延长转场等待后复跑 2 项，/tmp/nr-state-theme-final-render.log，exit 0。
- 实际 UIHostingController 承载编辑器/工坊，15 张截图逐张/矩阵检查（暖亚麻、胡桃木、反向日夜预览、滑杆区域、全屏预览）；/tmp/nr-state-theme-qa/。该证据不代表手工导航/硬件验收。


## 历史集成验收（2026-12-06，5dc25ac）

以下记录对应当时代码提交 5dc25ac；记录形成时全部实现留在 hjz101/bugfix-impl，未合并、未推送，原审查目录 arapaima 在 c4447ab / hjz101/bugfix-session。当前整批修复、正文首句修复及后续评审修复均已进入主工作区 main，完整受测版本为 `e4ea348d43d557e6ac8e8a01b559b50d2aae14d6`，本次双设备完整回归、构建与持久证据见 [main 当前版本验收](MAIN_ACCEPTANCE_20261206.md)。历史 348 项不能作为当前 main 的通过证明。以下保留前序复审纠正后的实现覆盖与历史条件，不把最早批次的提交说明单独当作已解决证据。

### 实现覆盖

| 范围 | 最终行为与主要提交 |
| --- | --- |
| 数值与本地资源 | timeFormat、主题 Double 与整数格式化在转换前验证和钳制；字体重复注册/文件清理；ef5f249、82c5ee2、3b9c8a6。 |
| 凭据外发与备份 | Bearer 限初始同源请求；WebDAV HTTPS、已应用的持久远端基线与条件写入，未知/较新/无验证版本不能被静默覆盖；AI 全文脱敏后截短；1f8939f、db3c0c0、4785d0d。 |
| 主题数据与编辑 | 未知枚举容错，损坏数组逐包恢复并在覆盖前保存原件；草稿会话一次提交，保存失败保留草稿，迟到导图失效，不因改名改写纸色跟随；3b9c8a6。 |
| 阅读正文与进度 | 章节候选成功后原子提交；乱序、失败与取消保留已展示章节；搜索锚定正文段落及命中范围，替换消失后回退；分页尾文保持可达；段评与转场/高亮修复；777eefe、f8ab7cc、512b2e4。 |
| 阅读器生命周期与性能 | 三处实际入口使用书籍身份；章节样式按输入缓存、规则预编译，100 次 TTS 位置变化不重建；回调使用实例 UUID 归属，同一已加载实例再次出现时恢复绑定，不重新加载或保存；c62d2c1。 |
| 音频与统计 | 秒数独立于文本偏移，能辨认的旧记录仅迁移一次；试听隔离、播放意图、会话激活失败、中断、暂停期间加载与旧 item 回调有门禁；Edge 取消传播且仅时钟纠偏可重试；读听区间不重叠并按本地午夜拆分；ed83998、12fabf9、1c94adc。 |
| Legado | 固定 4 条 worker、排队取消和总 deadline，所有原生桥等待遵守剩余预算；JSONPath 值不作为脚本源码；规则顶层分隔与替换美元语义修正；书源 Cookie 元数据、启用开关、HttpOnly、重定向和隔离 WebView 全链路接线；3c6213c。纯 CPU 死循环限制见下文。 |
| Wi-Fi 与导入 | 每次启动随机 token，Host/Origin 校验，8 连接/30 秒/80 MB 边界，拒绝不完整及不支持的请求体；端口冲突回退、原文件名和目录清理；JSON 书源默认禁用；TXT 编码/分章、EPUB 导航基准与解压限额修正；3f85bf2。 |
| 缓存与媒体切换 | 封面、音频、漫画共享任务取消和磁盘配额；漫画磁盘读取/解码离开 MainActor，键包含 headers；旧漫画/视频回调不能污染新集，壁纸复用缓存模糊图；7a45f93、762904d、2ac63fd。 |
| 设置与异步数据 | 解析书源缓存和订阅去重，刷新保留用户手改；Widget 同数量进度变化可刷新；Keychain 区分缺失与失败、保留旧值、防抖并显式重试；AI 请求取消与原配置归属；34151ff、3321f1b、77ae2eb、fb9c067。 |
| 隐私入口与迟到写入 | 冷启动入口先初始化锁，深链和有界文件队列在解锁后执行，文件 scope 保留至处理结束；独立窗口遮住嵌套全屏页；同步使播放器锁定，Reader/漫画/视频及 TTS 正文缓存均核对实时锁与代次，快速锁解也不放行旧请求；解锁不自动恢复旧播放；95d0360、2acd091、e766b22、5dc25ac。 |
| 分享与 UI | 每次导出文件独立；原生完成、拆卸和真实父页面关闭事件均清理本次文件，旧回调不关闭新分享；规则导入持久化去重；定时外观前台跨边界更新；报告所列列表、书封、引文和媒体控件使用书房 palette；5ae504a、71c7810、35c2dd1、9117167、d8b7c84、5eb0b1b。 |

### 完整正常签名回归

没有使用 only-testing、skip-testing 或 EXCLUDED_SOURCE_FILE_NAMES。命令为：

    xcodebuild -project NovelReader.xcodeproj -scheme NovelReader -destination 'platform=iOS Simulator,id=0ABF6856-30C5-4D70-89BD-46DF1542E955' -derivedDataPath /tmp/nr-dd-b7 -jobs 2 -parallel-testing-enabled NO test

- xcodebuild 退出码 0，TEST SUCCEEDED。
- XCTest 208 项、Swift Testing 140 项，共 348 项；xcresult 汇总 Passed、0 失败、0 跳过、0 预期失败。
- 3000 章 TOC 基准 0.073 秒（阈值 3 秒）；50 本 / 32 KB jsLib 复用基准 0.039 秒（阈值 2 秒）。
- 日志：/tmp/nr-final-full.log。
- 结果：/tmp/nr-dd-b7/Logs/Test/Test-NovelReader-2026.12.06_15-59-18-+0800.xcresult。
- 前置集成回归：Reader 51 项 / 6 suites、凭据/隐私/AI/分享 39 项均通过；日志 /tmp/nr-derived-reader-final-green.log、/tmp/nr-task9c-privacy-focused.log。两处跨分支测试夹具的 throws 接口在 9b141da 适配，没有改变生产错误处理或排除测试。
- xcresult 仍记录 3 条音频会话相关主线程性能 Runtime Warning；未据此宣称无运行时警告或已完成真机音频性能验收。

### 视觉与真实呈现证据

- 书房列表、书封、引文与表单：/tmp/nr-state-study-qa/，暖亚麻/胡桃木均检查。
- 主题编辑器、反向日夜预览及全屏预览：/tmp/nr-state-theme-qa/，15 张实际承载截图。
- Reader HUD / 搜索 / 设置 / 目录：/tmp/nr-derived-reader-final-1544/，12 张浅深纸色组合矩阵，另有换书后 B 第 2 章、隐私暂停重试截图；已检查矩阵和关键原图。
- 视频暂停/错误、声音笔记与漫画锁定：/tmp/nr-media-acceptance-20261206/，8 张实际渲染截图。
- 凭据状态与嵌套全屏之上的隐私锁：/tmp/nr-task9c-qa/，浅深色 4 张均检查。
- 原生分享由真实 Bookshelf / ThemeStudio 父页面呈现，通过受控 native dismissal delegate 事件验证清理；不把此证据称为手工滑动手势验收。
- 原报告的 HUD 配色不一致未在这轮矩阵复现；已复现的是 B 首次绑定后同一 Reader 实例消失/重现导致回调被清理且未重绑。没有证据声称旧 A 已覆盖 B 的进度。

### 明确保留的限制与条件项

1. 公开 JavaScriptCore API 仍不能抢占任意纯 CPU 死循环。调用方会按 deadline 返回，worker 数量有界，但无限脚本仍可占住 worker；4 条全部被占用后，执行能力要等进程重启恢复。这一项仅做了资源边界缓解，不能标为彻底修复，也没有使用私有 API。
2. 没有已确认的 %% 文法语义，保持未实现；JS 正则字面量内的 JSONPath 插值安全拒绝，需使用 RegExp 表达式。
3. 旧扁平 Cookie 无法恢复 HttpOnly / Secure / Path 等元数据，v3 不读取旧 jar，已有登录可能需要重新验证。历史音频秒数和文本字符偏移若已混写，也不能无歧义恢复；仅迁移可辨认记录。
4. 真机音量键翻页、来电/Siri/蓝牙/真实音频路由、硬件生物识别、外部 Files 授权及系统切换快照尚待设备验收；受控加载、会话适配器和真实宿主窗口测试不替代这些场景。
5. iPad 分享缺少 popover 锚点的原诊断未复现；实际系统分享面板能够呈现，因此未加推测性的锚点补丁。sourceHeader 递归和 SSE 分块 UTF-8 截断诊断也未成立，未为它们改动实现。
