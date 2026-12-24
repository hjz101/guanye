import type { ResourceKind } from "./api";

export interface AiDocEntry {
  key: ResourceKind;
  title: string;
  subtitle: string;
  filePath: string;
  downloadName: string;
}

export const AI_DOCS: readonly AiDocEntry[] = [
  {
    key: "theme",
    title: "主题文档",
    subtitle: "Schema v5 全量 .qtheme / JSON 指南",
    filePath: "/docs/theme.md",
    downloadName: "观页-AI主题创作文档.md",
  },
  {
    key: "bubble",
    title: "气泡文档",
    subtitle: "段评气泡 .css / .styles / .svg 规范",
    filePath: "/docs/bubble.md",
    downloadName: "观页-AI气泡创作文档.md",
  },
  {
    key: "bookDetail",
    title: "书籍详情文档",
    subtitle: "书籍详情页模板 .guanyedetail.json 规范",
    filePath: "/docs/book-detail.md",
    downloadName: "观页-AI书籍详情页文档.md",
  },
  {
    key: "widget",
    title: "手帐文档",
    subtitle: "阅读手帐小组件 .guanyewidget.json 规范",
    filePath: "/docs/journal-widget.md",
    downloadName: "观页-AI手帐小组件文档.md",
  },
];

export function getAiDoc(key: ResourceKind): AiDocEntry {
  return AI_DOCS.find((d) => d.key === key) ?? AI_DOCS[0];
}

function escHtml(s: string): string {
  return s
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function renderInline(raw: string): string {
  // Split inline code spans first so bold/link formatting doesn't mutate code contents
  const parts = raw.split(/(`[^`]+`)/g);
  return parts
    .map((part) => {
      if (part.startsWith("`") && part.endsWith("`") && part.length >= 2) {
        return `<code>${escHtml(part.slice(1, -1))}</code>`;
      }
      let s = escHtml(part);
      s = s.replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>");
      s = s.replace(
        /\[([^\]]+)\]\((https?:\/\/[^)]+)\)/g,
        '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>'
      );
      return s;
    })
    .join("");
}

/** Extracts the first fenced prompt block (handles both 3- and 4-backtick fences). */
export function extractFirstPromptBlock(md: string): string | null {
  const lines = md.replace(/\r\n/g, "\n").split("\n");
  for (let i = 0; i < lines.length; i++) {
    const open = lines[i].match(/^(`{3,})(\w*)\s*$/);
    if (!open) continue;
    const fence = open[1];
    const body: string[] = [];
    for (let j = i + 1; j < lines.length; j++) {
      if (lines[j].trim() === fence) {
        return body.join("\n").trim();
      }
      body.push(lines[j]);
    }
  }
  return null;
}

/** Minimal dependency-free Markdown renderer supporting 3/4-backtick fences, tables, quotes, and lists. */
export function renderMarkdown(md: string): string {
  const lines = md.replace(/\r\n/g, "\n").split("\n");
  const out: string[] = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];

    // Fenced code block (supports 3+ backticks so 4-backtick markdown wrappers render intact)
    const fenceMatch = line.match(/^(`{3,})([a-zA-Z0-9_-]*)\s*$/);
    if (fenceMatch) {
      const fence = fenceMatch[1];
      const lang = fenceMatch[2] || "text";
      const codeLines: string[] = [];
      i++;
      while (i < lines.length && lines[i].trim() !== fence) {
        codeLines.push(lines[i]);
        i++;
      }
      if (i < lines.length) i++;
      out.push(
        `<pre class="doc-pre" data-lang="${escHtml(lang)}"><code>${escHtml(codeLines.join("\n"))}</code></pre>`
      );
      continue;
    }

    if (!line.trim()) {
      i++;
      continue;
    }

    if (/^---+$/.test(line.trim())) {
      out.push("<hr />");
      i++;
      continue;
    }

    const heading = line.match(/^(#{1,4})\s+(.+)$/);
    if (heading) {
      const level = heading[1].length;
      out.push(`<h${level}>${renderInline(heading[2].trim())}</h${level}>`);
      i++;
      continue;
    }

    // Markdown table
    if (
      line.trim().startsWith("|") &&
      i + 1 < lines.length &&
      /^\|?[\s:-]+\|[\s|:-]+$/.test(lines[i + 1].trim())
    ) {
      const splitCells = (row: string) =>
        row
          .trim()
          .replace(/^\|/, "")
          .replace(/\|$/, "")
          .split("|")
          .map((c) => c.trim());
      const headers = splitCells(line);
      i += 2;
      const bodyRows: string[][] = [];
      while (i < lines.length && lines[i].trim().startsWith("|")) {
        bodyRows.push(splitCells(lines[i]));
        i++;
      }
      out.push(
        `<div class="doc-table-wrap"><table><thead><tr>${headers
          .map((h) => `<th>${renderInline(h)}</th>`)
          .join("")}</tr></thead><tbody>${bodyRows
          .map((r) => `<tr>${r.map((c) => `<td>${renderInline(c)}</td>`).join("")}</tr>`)
          .join("")}</tbody></table></div>`
      );
      continue;
    }

    // Blockquote
    if (line.trim().startsWith(">")) {
      const quoteLines: string[] = [];
      while (i < lines.length && lines[i].trim().startsWith(">")) {
        quoteLines.push(lines[i].replace(/^\s*>\s?/, ""));
        i++;
      }
      out.push(`<blockquote>${quoteLines.map((q) => (q.trim() ? `<p>${renderInline(q)}</p>` : "")).join("")}</blockquote>`);
      continue;
    }

    // Unordered or ordered list
    if (/^\s*([-*]|\d+\.)\s+/.test(line)) {
      const ordered = /^\s*\d+\.\s+/.test(line);
      const tag = ordered ? "ol" : "ul";
      const items: string[] = [];
      while (i < lines.length && /^\s*([-*]|\d+\.)\s+/.test(lines[i])) {
        items.push(lines[i].replace(/^\s*([-*]|\d+\.)\s+/, ""));
        i++;
      }
      out.push(`<${tag}>${items.map((it) => `<li>${renderInline(it)}</li>`).join("")}</${tag}>`);
      continue;
    }

    // Paragraph
    const para: string[] = [];
    while (
      i < lines.length &&
      lines[i].trim() &&
      !/^(`{3,}|#{1,4}\s|---+$|>|\s*([-*]|\d+\.)\s+|\|)/.test(lines[i])
    ) {
      para.push(lines[i].trim());
      i++;
    }
    if (para.length > 0) {
      out.push(`<p>${renderInline(para.join(" "))}</p>`);
    } else {
      i++;
    }
  }

  return out.join("\n");
}
