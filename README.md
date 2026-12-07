# 观页（NovelReader）

原生 iOS 26+ 小说阅读器（Swift 6 + SwiftUI + SwiftData + CoreText）。

## 核心功能

- **本地书架与导入**：支持导入 `TXT`（自动识别 UTF-8 / BOM / GB18030 / Big5 / UTF-16、正则自动分章、UTF-8 字节偏移 O(1) 懒加载）与 `EPUB`（`ZIPFoundation` 解包 + OPF/NCX/nav 目录 + `SwiftSoup` 清洗提取）。
- **CoreText 阅读引擎**：精准分页、字符偏移锚定（切换字号/行距/字体/旋屏不丢位置），支持仿真翻页（`pageCurl`）、水平平移（`scroll`）与上下滚动，内置 5 套阅读主题、目录跳转与书签管理。
- **自有后端 API 适配**：统一 `BookContentProvider` 抽象，内置 Mock 示例数据与标准 REST JSON 协议（Bearer Token 存于系统 Keychain），阅读时自动预加载后续 2 章并本地缓存。
- **开源书源 3.0（Legado）引擎**：支持通过剪贴板 / 文件 / URL 导入阅读 3.0 JSON 书源，支持 CSS / 简写规则 / XPath / JSONPath / 正则净化 / 组合器（`||`、`&&`）/ 沙盒化 `JavaScriptCore`（`@js:`、`<js>`）、多源并发搜索及内置单源调试器。
- **书架追更雷达**：按钮或下拉刷新检查所有已启用书源的在线小说目录，默认 3 路并发，与其他 Legado 操作共享 4 个执行工作器，单书含排队及预缓存限时 30 秒，可取消；进度胶囊及成功、失败、取消分开显示。隐私锁中断检查，解锁后需手动重启；取消或超时后的迟到结果不会写回，旧请求真正停止前仍占用原并发预算。默认仅检查目录，可开启并持久保存「自动预缓存最新章」：仅有新增且最新章尚无缓存时下载正文，缓存失败不掩盖目录检查成功。持久保存全部未读章节数及最后成功检查时间，封面以 `+N` 显示未读；读到章节末页或上下滚动至正文末尾计为读完，跳读按连续进度清除此前章节，支持非零起点及稀疏章节序号。「最近更新」按每本书在本机确认新增章节的时刻排序，无新增或失败不会升位。

## 项目结构

```text
NovelReader.xcodeproj          # Xcode 工程（部署目标 iOS 26.0，Swift 6）
NovelReader/
  App/                         # 入口、SwiftData Container、阅读偏好设置
  Models/                      # Book, Chapter, Bookmark, BookSourceRecord
  Providers/                   # LocalTXTProvider, LocalEPUBProvider, CustomAPIProvider, Legado/
  ReaderEngine/                # CoreText TextPaginator, ReaderPageViewController, ReaderViewModel
  Views/                       # Bookshelf, Discover, Reader, Settings
  Resources/                   # Info.plist, PrivacyInfo.xcprivacy, Assets
NovelReaderTests/              # 单元测试
```

## 本地运行与测试

1. 使用 Xcode 打开 `NovelReader.xcodeproj`（首次打开会自动拉取 SPM 依赖：`SwiftSoup`、`ZIPFoundation`、`KSPlayer`）。
2. 命令行构建应用、Widget 并运行全部测试（自动选择本机已安装的 iOS 26+ iPhone 模拟器）：
   ```bash
   ./scripts/verify.sh
   ```
   支持继续传入 `xcodebuild` 参数，例如 `./scripts/verify.sh -only-testing:NovelReaderTests/WebDAVBackupTests`。结果包路径会在开头输出。推送分支和创建 PR 时，GitHub Actions 使用同一个入口验证。

备份范围、同步冲突处理和阅读回归验收见 [可靠性验证说明](docs/RELIABILITY.md)。

## 自有后端 REST API 约定

配置于「设置 → 自有后端 API」（兼容直接返回 JSON 数组或 `{"items": [...]}` / `{"data": [...]}` 包裹）：

- `GET /api/v1/books/search?q={keyword}` → `[{"id","title","author","intro","coverUrl","latestChapter"}]`
- `GET /api/v1/books/{id}/chapters` → `[{"id","index","title","contentUrl"}]`
- `GET /api/v1/chapters/{id}/content` → `{"content": "章节正文..."}`

## TestFlight 分发检查清单

1. **签名与标识**：在 Xcode `Signing & Capabilities` 中选择你的 Apple Developer Team，并将 `PRODUCT_BUNDLE_IDENTIFIER`（当前 `com.novelreader.app`）改为你自己的唯一反转域名。
2. **合规红线**：本仓库**不预置**任何第三方网络书源或版权内容；小范围亲友分享优先使用 TestFlight **内部测试（Internal Testing）**；若提交外部测试，保持纯净本地阅读器与自定义接口定位。
3. **隐私清单**：已内置 `PrivacyInfo.xcprivacy`（仅声明本地 `UserDefaults` 使用，无追踪与数据收集）。
4. **应用图标**：上线前在 `NovelReader/Resources/Assets.xcassets/AppIcon.appiconset` 放入 1024×1024 PNG 图标。
5. **系统版本**：当前工程部署目标为 iOS 26.0。降低部署目标前，需要检查源码 API 可用性并验证所有依赖；当前文档不声明 iOS 18+ 兼容。
