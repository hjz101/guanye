import Foundation

/// Standard REST JSON DTOs for a self-hosted novel backend.
struct APIBookDTO: Codable, Sendable {
    let id: String
    let title: String
    let author: String?
    let intro: String?
    let coverUrl: String?
    let latestChapter: String?
}

struct APIChapterDTO: Codable, Sendable {
    let id: String
    let index: Int?
    let title: String
    let contentUrl: String?
}

struct APIChapterContentDTO: Codable, Sendable {
    let content: String
}

private struct APIListEnvelope<T: Codable>: Codable {
    let items: [T]?
    let data: [T]?
}

/// REST JSON adapter for user's own novel backend API.
/// Expected endpoints (supports either bare JSON arrays or {"items":[...]} / {"data":[...]} envelopes):
/// - GET {baseURL}/api/v1/books/search?q={keyword}
/// - GET {baseURL}/api/v1/books/{bookID}/chapters
/// - GET {baseURL}/api/v1/chapters/{chapterID}/content (or explicit chapter.url)
struct CustomAPIProvider: BookContentProvider, Sendable {
    let config: CustomAPISettingsSnapshot
    let session: URLSession

    init(config: CustomAPISettingsSnapshot, session: URLSession = .shared) {
        self.config = config
        self.session = session
    }

    func search(keyword: String) async throws -> [SearchBookResult] {
        if config.useMockMode {
            return MockCustomAPIProvider.search(keyword: keyword)
        }
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("请先在「设置 → 自有后端 API」配置有效的接口地址，或开启内置 Mock 模式。")
        }

        var components = URLComponents(url: base.appendingPathComponent("api/v1/books/search"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "q", value: keyword)]
        guard let url = components?.url else {
            throw BookProviderError.networkError("搜索 URL 无效")
        }

        let data = try await sendGET(url: url)
        let books = try Self.decodeList(APIBookDTO.self, from: data)

        return books.map { dto in
            SearchBookResult(
                id: "api:\(dto.id)",
                title: dto.title,
                author: dto.author ?? "未知作者",
                intro: dto.intro ?? "",
                coverURL: dto.coverUrl,
                bookURL: dto.id,
                tocURL: dto.id,
                latestChapter: dto.latestChapter,
                sourceName: "自有 API",
                sourceIdentifier: dto.id,
                sourceType: .customAPI
            )
        }
    }

    func fetchChapters(for book: BookDescriptor) async throws -> [ChapterMeta] {
        if config.useMockMode || book.sourceIdentifier.hasPrefix("mock-") {
            return MockCustomAPIProvider.chapters(forBookID: book.sourceIdentifier)
        }
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("未配置自有后端 API 地址")
        }
        let bookID = book.sourceIdentifier.isEmpty ? book.bookURL : book.sourceIdentifier
        let url = base.appendingPathComponent("api/v1/books/\(bookID)/chapters")
        let data = try await sendGET(url: url)
        let dtos = try Self.decodeList(APIChapterDTO.self, from: data)

        return dtos.enumerated().map { offset, dto in
            let chapterURL = dto.contentUrl?.isEmpty == false ? dto.contentUrl! : dto.id
            return ChapterMeta(
                index: dto.index ?? offset,
                title: dto.title,
                url: chapterURL
            )
        }
    }

    func fetchContent(for book: BookDescriptor, chapter: ChapterMeta) async throws -> String {
        if config.useMockMode || book.sourceIdentifier.hasPrefix("mock-") {
            return MockCustomAPIProvider.content(bookID: book.sourceIdentifier, chapterIndex: chapter.index)
        }
        guard let base = normalizedBaseURL else {
            throw BookProviderError.notConfigured("未配置自有后端 API 地址")
        }

        let url: URL
        if chapter.url.lowercased().hasPrefix("http://") || chapter.url.lowercased().hasPrefix("https://"),
           let absolute = URL(string: chapter.url) {
            url = absolute
        } else {
            url = base.appendingPathComponent("api/v1/chapters/\(chapter.url)/content")
        }

        let data = try await sendGET(url: url)
        if let dto = try? JSONDecoder().decode(APIChapterContentDTO.self, from: data) {
            return dto.content
        }
        if let plain = String(data: data, encoding: .utf8), !plain.isEmpty {
            return plain
        }
        throw BookProviderError.parseError("章节正文响应格式无法解析")
    }

    func fetchComments(for book: BookDescriptor, chapter: ChapterMeta) async -> ChapterCommentsBundle {
        if config.useMockMode || book.sourceIdentifier.hasPrefix("mock-") {
            return MockCustomAPIProvider.comments(bookID: book.sourceIdentifier, chapterIndex: chapter.index)
        }
        guard let base = normalizedBaseURL, !chapter.url.isEmpty else {
            return .empty
        }
        let url: URL
        if chapter.url.lowercased().hasPrefix("http://") || chapter.url.lowercased().hasPrefix("https://"),
           let absolute = URL(string: chapter.url + "/comments") {
            url = absolute
        } else {
            url = base.appendingPathComponent("api/v1/chapters/\(chapter.url)/comments")
        }
        guard let data = try? await sendGET(url: url),
              let bundle = try? JSONDecoder().decode(ChapterCommentsBundle.self, from: data) else {
            return .empty
        }
        return bundle
    }

    func testConnection() async throws -> String {
        if config.useMockMode {
            return "当前为内置 Mock 模式，共 \(MockCustomAPIProvider.allBooks.count) 本示例书籍可用。"
        }
        let results = try await search(keyword: "test")
        return "连接成功，搜索接口返回 \(results.count) 条记录。"
    }

    // MARK: - Helpers

    private var normalizedBaseURL: URL? {
        guard !config.baseURL.isEmpty,
              let url = URL(string: config.baseURL),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private func isSameOriginAsBase(_ url: URL) -> Bool {
        guard let base = normalizedBaseURL else { return false }
        let defaultPort = base.scheme?.lowercased() == "https" ? 443 : 80
        return url.scheme?.lowercased() == base.scheme?.lowercased()
            && url.host?.lowercased() == base.host?.lowercased()
            && (url.port ?? defaultPort) == (base.port ?? defaultPort)
    }

    private func sendGET(url: URL) async throws -> Data {
        if let error = config.credentialFailure { throw error }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Bearer credentials must never be sent to a host the user did not configure.
        // Server-supplied absolute chapter/comment URLs are data, not trusted endpoints.
        if !config.bearerToken.isEmpty, isSameOriginAsBase(url) {
            request.setValue("Bearer \(config.bearerToken)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await ProviderRequestLifetime.data(for: request, session: session)
        guard let http = response as? HTTPURLResponse else {
            throw BookProviderError.networkError("无效的 HTTP 响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw BookProviderError.networkError("HTTP \(http.statusCode)")
        }
        return data
    }

    static func decodeList<T: Codable>(_ type: T.Type, from data: Data) throws -> [T] {
        let decoder = JSONDecoder()
        if let direct = try? decoder.decode([T].self, from: data) {
            return direct
        }
        if let envelope = try? decoder.decode(APIListEnvelope<T>.self, from: data) {
            if let items = envelope.items { return items }
            if let wrapped = envelope.data { return wrapped }
        }
        throw BookProviderError.parseError("无法解析 JSON 列表响应")
    }
}

/// Built-in demo data for validating the full Custom API search → detail → bookshelf → reading pipeline offline.
enum MockCustomAPIProvider {
    private struct MockBook {
        let id: String
        let title: String
        let author: String
        let intro: String
        let chapters: [(title: String, body: String)]
    }

    private static let catalog: [MockBook] = [
        MockBook(
            id: "mock-changan",
            title: "长安夜行录（示例）",
            author: "观页示例作者",
            intro: "用于演示自有后端 API 接入的内置示例小说。盛唐秋夜，坊门落锁之后，一段围绕古卷与更夫的悬疑故事悄然展开。",
            chapters: [
                (
                    "第一章 朱雀街的灯笼",
                    """
                    立秋后的长安城，暮色比往日来得更早些。暮鼓三百声刚落，一百零八坊的坊门便陆续闭紧，唯独朱雀大街两侧的巡街灯笼还摇曳在秋风里。
                    沈砚把油纸伞收拢靠在门廊下，抬手掸去衣袖上的细雨。他从怀中取出一枚半截铜鱼符，借着檐下昏黄的烛光仔细端详。鱼符边缘磨损极重，背面却隐约刻着一个“肆”字。
                    “这东西不是西市当铺的物件。”坐在柜台后的老掌柜头也不抬，拨弄着算盘珠子，“三年前东市火灾之前，司天监曾丢过一匣星图，锁匣的暗扣就是这种制式。”
                    沈砚眉头微挑，刚要开口追问，门外石板路上忽然传来一阵急促而凌乱的马蹄声。雨水被马蹄溅起，拍在木门上发出沙沙的响动。
                    """
                ),
                (
                    "第二章 曲江池旧案",
                    """
                    次日寅时，细雨初歇。曲江池畔柳枝垂水，薄雾笼罩着远处的杏园。
                    巡城校尉站在石桥边，望着水面漂浮的一只半沉木匣，脸色铁青。木匣表面涂着防水的桐油，锁孔处却被人用利器撬开了半寸。
                    沈砚蹲下身，用竹签轻轻拨开匣缝里的淤泥。里头没有金银细软，只有三页浸湿后仍字迹清晰的特制麻纸，纸角盖着一枚朱砂残印。
                    “这不是寻常失窃。”沈砚将麻纸小心展平在油布上，“每页纸上记的，都是今后三个月长安各坊更夫轮值的时间与暗语。”
                    微风吹过水面，涟漪层层散开，仿佛将整座长安城沉睡的秘密也一同搅动起来。
                    """
                ),
                (
                    "第三章 钟楼余响",
                    """
                    正午时分，大慈恩寺的钟声远远传开。沈砚沿着石阶拾级而上，塔内光线昏暗，唯有每一层券门透进一道斜斜的天光。
                    登至第四层时，石栏旁早已有位青衫书生负手而立。听见脚步声，那人缓缓转身，目光落在沈砚腰间的铜鱼符上，微微一笑。
                    “我猜过很多人会来，却没想到是最年轻的一位录事参军。”书生抬手指了指窗外棋盘般规整的坊市，“你看长安城，白昼井然有序，可到了子夜，真正维系这座城的，其实是那几百盏彼此呼应的孤灯。”
                    沈砚没有接话，只是将那三页麻纸放在石栏上，静静看着对方的眼睛。真相的拼图，此刻终于显露出了第一道清晰的轮廓。
                    """
                )
            ]
        ),
        MockBook(
            id: "mock-starlight",
            title: "星环守望者（示例）",
            author: "观页示例作者",
            intro: "木星轨道维修站的最后一名值守工程师，在例行巡检中截获了一段来自三十年前失联科考船的加密日志。",
            chapters: [
                (
                    "第一章 静默轨道",
                    """
                    维修站“北冕七号”绕行在木星外环边缘，每七十二小时经历一次漫长的星蚀。当太阳完全隐入气态巨行星背后时，舷窗外只剩探测器阵列零星闪烁的航标灯。
                    林澈把咖啡袋固定在控制台磁吸槽里，顺手调出高频监听频道的夜间记录。原本应该是一条平直底噪的曲线，在凌晨两点十四分的位置，突然出现了十二段间隔精确到毫秒的脉冲。
                    他将脉冲序列导入解码器，屏幕上逐行跳出一串早已退役的旧版通信呼号——“远望号，1998-B”。
                    那艘飞船早在三十年前的深空测绘任务中就被正式宣布失联。
                    """
                ),
                (
                    "第二章 冰环回声",
                    """
                    林澈换上舱外巡检服，沿着主桁架滑向三号中继天线。真空里听不到任何声音，耳机里只有自己平稳的呼吸和生命维持系统的低频提示音。
                    他用激光校准仪对准信号来向，光束最终落在了外环冰带深处一块不起眼的碎冰集群上。高倍光学镜头拉近后，冰层折射出的微光里，隐约露出一截印着红白涂装的钛合金舱壁。
                    “原来你一直停在引力平衡点上。”林澈低声自语，按下通讯键，向轨道中心发出了十年来第一条红色优先级的回收申请。
                    """
                )
            ]
        )
    ]

    static var allBooks: [SearchBookResult] {
        catalog.map { book in
            SearchBookResult(
                id: "api:\(book.id)",
                title: book.title,
                author: book.author,
                intro: book.intro,
                coverURL: nil,
                bookURL: book.id,
                tocURL: book.id,
                latestChapter: book.chapters.last?.title,
                sourceName: "自有 API（Mock）",
                sourceIdentifier: book.id,
                sourceType: .customAPI
            )
        }
    }

    static func search(keyword: String) -> [SearchBookResult] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allBooks }
        return allBooks.filter {
            $0.title.localizedCaseInsensitiveContains(q) ||
            $0.author.localizedCaseInsensitiveContains(q) ||
            $0.intro.localizedCaseInsensitiveContains(q)
        }
    }

    static func chapters(forBookID id: String) -> [ChapterMeta] {
        guard let book = catalog.first(where: { $0.id == id }) else { return [] }
        return book.chapters.enumerated().map { idx, ch in
            ChapterMeta(index: idx, title: ch.title, url: "\(id)-ch-\(idx)")
        }
    }

    static func content(bookID: String, chapterIndex: Int) -> String {
        guard let book = catalog.first(where: { $0.id == bookID }),
              book.chapters.indices.contains(chapterIndex) else {
            return "未找到该章节内容。"
        }
        return book.chapters[chapterIndex].body
    }

    static func comments(bookID: String, chapterIndex: Int) -> ChapterCommentsBundle {
        if bookID == "mock-changan" && chapterIndex == 0 {
            return ChapterCommentsBundle(anchors: [
                CommentAnchor(
                    id: "mock-p0",
                    paragraphIndex: 0,
                    kind: .paragraph,
                    count: 28,
                    previewText: "立秋后的长安城，暮色比往日来得更早些。",
                    title: "段评",
                    nativeComments: [
                        ChapterCommentItem(author: "长安夜游神", content: "开篇一句暮鼓三百声，盛唐宵禁的氛围直接拉满了！", likes: 164, isGodComment: true, createdAt: "2小时前"),
                        ChapterCommentItem(author: "青衫客", content: "唐代长安一百零八坊，日落闭坊门，这个细节很考究。", likes: 52, isGodComment: false, createdAt: "5小时前"),
                        ChapterCommentItem(author: "秋风细雨", content: "每次看悬疑古风最喜欢雨夜开场。", likes: 19, isGodComment: false, createdAt: "昨天")
                    ]
                ),
                CommentAnchor(
                    id: "mock-god-1",
                    paragraphIndex: 1,
                    kind: .godComment,
                    count: 1,
                    previewText: "半截铜鱼符刻着“肆”字，前面肯定还有壹贰叁，大伏笔预警！",
                    title: "神评",
                    nativeComments: [
                        ChapterCommentItem(author: "逻辑推理机", content: "半截铜鱼符刻着“肆”字，前面肯定还有壹贰叁，大伏笔预警！", likes: 312, isGodComment: true, createdAt: "1天前"),
                        ChapterCommentItem(author: "二刷读者", content: "剧透警告：第三章的青衫书生腰间就有线索，先插个眼。", likes: 89, isGodComment: false, createdAt: "18小时前")
                    ]
                ),
                CommentAnchor(
                    id: "mock-p2",
                    paragraphIndex: 2,
                    kind: .paragraph,
                    count: 14,
                    previewText: "三年前东市火灾之前，司天监曾丢过一匣星图",
                    title: "段评",
                    nativeComments: [
                        ChapterCommentItem(author: "司天监摸鱼员", content: "老掌柜绝对不简单，一个当铺掌柜怎么知道司天监暗扣制式？", likes: 96, isGodComment: true, createdAt: "3小时前")
                    ]
                ),
                CommentAnchor(
                    id: "mock-ch0",
                    paragraphIndex: -1,
                    kind: .chapter,
                    count: 46,
                    previewText: "本章说 · 46 条热议",
                    title: "本章说",
                    nativeComments: [
                        ChapterCommentItem(author: "盛唐考据党", content: "第一章节奏极稳，鱼符、星图、雨夜马蹄三个钩子一气呵成。", likes: 208, isGodComment: true, createdAt: "4小时前"),
                        ChapterCommentItem(author: "熬夜追更人", content: "刚打开就停不下来了，求加更！", likes: 41, isGodComment: false, createdAt: "1小时前")
                    ]
                )
            ])
        }

        return ChapterCommentsBundle(anchors: [
            CommentAnchor(
                id: "mock-ch-generic-\(chapterIndex)",
                paragraphIndex: -1,
                kind: .chapter,
                count: 6,
                previewText: "本章说 · 欢迎留下你的想法",
                title: "本章说",
                nativeComments: [
                    ChapterCommentItem(author: "观页书友", content: "这一章的氛围描写很有画面感，期待后续展开。", likes: 18, isGodComment: true, createdAt: "刚刚")
                ]
            )
        ])
    }
}
