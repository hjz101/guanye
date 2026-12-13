# 观页（NovelReader）

观页是面向 iPhone 和 iPad 的原生阅读器，支持 iOS / iPadOS 26.0 及以上版本。应用使用 Swift 6、SwiftUI 和 SwiftData，小说正文由 CoreText 排版。

## 核心功能

- **本地书架与导入**支持 TXT、EPUB、PDF、CBZ 漫画包和本地音频，也可从 OPDS 私有书库或通过局域网 Wi-Fi 传书导入。TXT 支持 UTF-8、GB18030、Big5 和 UTF-16 编码识别、正则分章与按章懒加载。EPUB 支持目录与插图。
- **CoreText 阅读引擎**支持仿真翻页、水平平移、上下滚动与横屏双栏。重新分页时按字符偏移恢复位置，支持目录跳转、书签与批注。
- **自有后端 API**提供 Mock 示例和 REST JSON 接入，Bearer Token 存于系统钥匙串。阅读时支持预加载并缓存后续章节。
- **Legado 3.0 书源**由用户从剪贴板、文件或 URL 自行导入 JSON。观页提供多源并发搜索及单源调试，支持 CSS、XPath、JSONPath、正则、组合器（`||`、`&&`）和 JavaScript 规则（`@js:`、`<js>`）。
- **主题与听书**支持自定义浅色和深色壁纸、导入与导出 `.qtheme` 主题包，以及 TTS 朗读和环境音。[主题制作指南](docs/AI_THEME_PROMPT_GUIDE.md)
- **阅读手账与备份**支持阅读目标、统计和小组件，并可通过 WebDAV 合并备份与恢复书架记录。[备份范围与恢复说明](docs/RELIABILITY.md#webdav-备份范围)
- **书架追更雷达**：按钮或下拉刷新检查所有已启用书源的在线小说目录，默认 3 路并发，与其他 Legado 操作共享 4 个执行工作器，单书含排队及预缓存限时 30 秒，可取消；进度胶囊及成功、失败、取消分开显示。隐私锁中断检查，解锁后需手动重启；取消或超时后的迟到结果不会写回，旧请求真正停止前仍占用原并发预算。默认仅检查目录，可开启并持久保存「自动预缓存最新章」：仅有新增且最新章尚无缓存时下载正文，缓存失败不掩盖目录检查成功。持久保存全部未读章节数及最后成功检查时间，封面以 `+N` 显示未读；读到章节末页或上下滚动至正文末尾计为读完，跳读按连续进度清除此前章节，支持非零起点及稀疏章节序号。「最近更新」按每本书在本机确认新增章节的时刻排序，无新增或失败不会升位。

## 项目结构

```text
NovelReader.xcodeproj          # Xcode 工程与共享 Scheme
NovelReader/
  App/                         # 入口、SwiftData Container、阅读偏好设置
  Models/                      # Book, Chapter, Bookmark, BookSourceRecord
  Providers/                   # LocalTXTProvider, LocalEPUBProvider, CustomAPIProvider, Legado/
  ReaderEngine/                # CoreText TextPaginator, ReaderPageViewController, ReaderViewModel
  Theme/                       # 调色板、主题配置、主题包与资源管理
  Views/                       # Bookshelf, Discover, Reader, Settings
  Resources/                   # Info.plist, PrivacyInfo.xcprivacy, Assets
NovelReaderWidgets/            # Widget 与控制中心控件
SharedWidgetKit/               # 应用与 Widget 共享的数据和控件 Intent
NovelReaderTests/              # 单元测试
GuanyeFeatureUITests/          # UI 测试
```

## 本地运行与测试

在 Xcode 中打开 `NovelReader.xcodeproj`，选择 `NovelReader` scheme。Xcode 会解析 `SwiftSoup`、`ZIPFoundation`、`swift-psl` 和 `SwiftDraw` 四个 Swift Package Manager 依赖。

安装 iOS 26 或更新版本的 iPhone 模拟器运行时并备好 Python 3 后，在仓库根目录运行以下命令。脚本会选择已安装的 iPhone 模拟器，构建应用和 Widget，并运行单元测试与 UI 测试。

```bash
./scripts/verify.sh
```

脚本输出 `.xcresult` 路径，并接受额外的 `xcodebuild` 参数。只跑 WebDAV 备份测试时可用 `./scripts/verify.sh -only-testing:NovelReaderTests/WebDAVBackupTests`。GitHub Actions 在推送和 PR 时调用同一脚本。

备份范围、同步冲突处理和阅读回归验收见 [可靠性验证说明](docs/RELIABILITY.md)。

## 自有后端 REST API 约定

配置于「设置 → 自有后端 API」（兼容直接返回 JSON 数组或 `{"items": [...]}` / `{"data": [...]}` 包裹）：

- `GET /api/v1/books/search?q={keyword}` → `[{"id","title","author","intro","coverUrl","latestChapter"}]`
- `GET /api/v1/books/{id}/chapters` → `[{"id","index","title","contentUrl"}]`
- `GET /api/v1/chapters/{id}/content` → `{"content": "章节正文..."}`

## TestFlight 分发检查清单

1. 在 Xcode 的 `Signing & Capabilities` 为应用与 Widget 选择 Apple Developer Team。使用自己的标识分发时，同步配置两个 target 的 Bundle ID、App Groups entitlement 和 `SharedWidgetKit/ReadingWidgetShared.swift` 中的共享套件名称。
2. 随应用和 Widget 提供各自的 `PrivacyInfo.xcprivacy`。提交前根据分发构建实际启用的功能核对隐私信息。
3. 仓库已包含 1024×1024 默认应用图标。归档前确认 `AppIcon` 使用当前要分发的图标。
4. 在真机验证本地导入、阅读进度恢复、WebDAV 与 Widget 数据共享。[真机验收说明](docs/RELIABILITY.md#手动验收)
