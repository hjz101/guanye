import Foundation

// MARK: - Curated Editable CSS + SVG Templates

struct ReaderCSSTemplate: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let badge: String
    let css: String
}

enum ReaderCSSTemplates {
    static let diamondDividerSVG = """
    <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 160 12'><line x1='4' y1='6' x2='68' y2='6' stroke='currentColor' stroke-width='1' opacity='0.45'/><polygon points='80,1 85,6 80,11 75,6' fill='currentColor' opacity='0.85'/><line x1='92' y1='6' x2='156' y2='6' stroke='currentColor' stroke-width='1' opacity='0.45'/></svg>
    """

    static let brushDividerSVG = """
    <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 220 14'><path d='M4,8 Q55,3 110,7 T216,6' fill='none' stroke='currentColor' stroke-width='2.4' stroke-linecap='round' opacity='0.72'/><circle cx='110' cy='7' r='2.2' fill='currentColor'/></svg>
    """

    static let speechBubbleSVG = """
    <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 48 26'><path d='M10,2 H38 A8,8 0 0 1 46,10 V14 A8,8 0 0 1 38,22 H16 L9,25.5 L11,22 H10 A8,8 0 0 1 2,14 V10 A8,8 0 0 1 10,2 Z' fill='var(--accent)' fill-opacity='0.14' stroke='var(--accent)' stroke-width='1.3'/></svg>
    """

    static let sealStampSVG = """
    <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 40 24'><rect x='1.5' y='1.5' width='37' height='21' rx='3' fill='var(--accent)' fill-opacity='0.10' stroke='var(--accent)' stroke-width='1.4'/><rect x='4' y='4' width='32' height='16' rx='1.5' fill='none' stroke='var(--accent)' stroke-width='0.6' stroke-dasharray='2,1.5'/></svg>
    """

    static let quoteMarkSVG = """
    <svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 36 28'><path d='M6,16 C6,8 11,4 16,3 L17,6 C13,7 11,10 11,13 H16 V24 H6 Z M21,16 C21,8 26,4 31,3 L32,6 C28,7 26,10 26,13 H31 V24 H21 Z' fill='var(--accent)' opacity='0.16'/></svg>
    """

    static let chapterTitleTemplates: [ReaderCSSTemplate] = [
        ReaderCSSTemplate(
            id: "title.cleanLine",
            name: "清朗细线",
            badge: "CSS",
            css: """
            font-size: 23px;
            font-weight: 700;
            text-align: left;
            padding: 4px 0 10px 0;
            margin-bottom: 18px;
            border-bottom: 1.5px solid var(--accent);

            .chapter-kicker {
              font-size: 12px;
              letter-spacing: 1.5px;
              color: var(--accent);
            }
            """
        ),
        ReaderCSSTemplate(
            id: "title.brushSVG",
            name: "水墨笔刷",
            badge: "SVG",
            css: """
            font-size: 24px;
            font-weight: 700;
            text-align: center;
            padding: 6px 0 18px 0;
            margin-bottom: 16px;
            background-image: url("data:image/svg+xml,\(brushDividerSVG)");
            background-size: 180px 12px;
            background-position: bottom center;

            .chapter-kicker {
              font-size: 11px;
              letter-spacing: 2px;
              color: var(--accent);
              text-align: center;
            }
            """
        ),
        ReaderCSSTemplate(
            id: "title.diamondSVG",
            name: "古籍鱼尾",
            badge: "SVG",
            css: """
            font-family: songti;
            font-size: 24px;
            font-weight: 600;
            text-align: center;
            padding: 6px 0 16px 0;
            margin-bottom: 18px;
            background-image: url("data:image/svg+xml,\(diamondDividerSVG)");
            background-size: 160px 12px;
            background-position: bottom center;

            .chapter-kicker {
              font-size: 11px;
              letter-spacing: 2.5px;
              color: var(--ink-secondary);
              text-align: center;
            }
            """
        ),
        ReaderCSSTemplate(
            id: "title.prismBanner",
            name: "棱镜渐变卡",
            badge: "CSS",
            css: """
            font-size: 22px;
            font-weight: 700;
            text-align: left;
            padding: 10px 14px;
            margin-bottom: 18px;
            border-left: 3.5px solid var(--accent);
            border-radius: 10px;
            background: linear-gradient(90deg, rgba(0, 122, 255, 0.12), rgba(0, 122, 255, 0.02));

            .dark {
              background: linear-gradient(90deg, rgba(56, 189, 248, 0.18), rgba(56, 189, 248, 0.03));
            }
            """
        )
    ]

    static let commentBubbleTemplates: [ReaderCSSTemplate] = [
        ReaderCSSTemplate(
            id: "bubble.speechSVG",
            name: "对话尖角气泡",
            badge: "SVG",
            css: """
            color: var(--accent);
            font-size: 11px;
            font-weight: 600;
            padding: 2px 8px 4px 8px;
            background-image: url("data:image/svg+xml,\(speechBubbleSVG)");
            background-size: 100% 100%;
            svg-cap-insets: 8 12 10 14;
            """
        ),
        ReaderCSSTemplate(
            id: "bubble.liquidCapsule",
            name: "液态微胶囊",
            badge: "CSS",
            css: """
            color: var(--accent);
            font-size: 11px;
            font-weight: 600;
            padding: 1.5px 7px;
            border-radius: 999px;
            background: rgba(0, 122, 255, 0.12);
            border: 0.8px solid var(--accent);

            ::before { content: "✦"; }
            .dark { background: rgba(56, 189, 248, 0.18); }
            """
        ),
        ReaderCSSTemplate(
            id: "bubble.sealSVG",
            name: "古风双边印",
            badge: "SVG",
            css: """
            color: var(--accent);
            font-size: 10.5px;
            font-weight: 700;
            padding: 2px 7px;
            background-image: url("data:image/svg+xml,\(sealStampSVG)");
            background-size: 100% 100%;
            svg-cap-insets: 6 8 6 8;
            """
        ),
        ReaderCSSTemplate(
            id: "bubble.brackets",
            name: "极简括弧",
            badge: "CSS",
            css: """
            color: var(--accent);
            font-size: 11px;
            font-weight: 600;
            opacity: 0.85;
            ::before { content: "〔"; }
            ::after { content: "〕"; }
            """
        )
    ]

    static let godCommentTemplates: [ReaderCSSTemplate] = [
        ReaderCSSTemplate(
            id: "god.quoteSVG",
            name: "引文水印卡",
            badge: "SVG",
            css: """
            padding: 8px 12px;
            border-radius: 10px;
            background-color: rgba(0, 122, 255, 0.06);
            border-left: 3px solid var(--accent);
            background-image: url("data:image/svg+xml,\(quoteMarkSVG)");
            background-size: 28px 22px;
            background-position: top right;

            .god-comment-tag {
              content: "神评";
              color: var(--accent);
              font-weight: 700;
            }
            .god-comment-tag::after { content: " · "; }
            .god-comment-text {
              color: var(--ink-secondary);
              font-size: 13px;
            }
            .dark { background-color: rgba(255, 255, 255, 0.06); }
            """
        ),
        ReaderCSSTemplate(
            id: "god.accentBar",
            name: "极简左竖条",
            badge: "CSS",
            css: """
            padding: 4px 10px;
            border-left: 2.8px solid var(--accent);

            .god-comment-tag {
              content: "热评";
              color: var(--accent);
              font-weight: 600;
            }
            .god-comment-tag::after { content: "｜"; }
            """
        ),
        ReaderCSSTemplate(
            id: "god.dashedNote",
            name: "虚线批注框",
            badge: "CSS",
            css: """
            padding: 7px 11px;
            border-radius: 6px;
            border: 1px dashed var(--accent);
            background-color: rgba(128, 128, 128, 0.05);

            .god-comment-tag {
              content: "「神评」";
              color: var(--accent);
              font-weight: 700;
            }
            .god-comment-tag::after { content: " "; }
            """
        )
    ]
}
