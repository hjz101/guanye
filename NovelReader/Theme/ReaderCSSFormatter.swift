import Foundation

extension ReaderCSSStyleSheet {

    /// Common CSS variable & gradient chips for quick insertion in the inline CSS editor.
    static let commonVariableChips: [(label: String, code: String)] = [
        ("var(--accent)", "var(--accent)"),
        ("var(--ink)", "var(--ink)"),
        ("var(--ink-secondary)", "var(--ink-secondary)"),
        ("var(--paper)", "var(--paper)"),
        ("var(--card)", "var(--card)"),
        ("淡主题底", "background: rgba(var(--accent-rgb), 0.12);"),
        ("线性渐变", "background: linear-gradient(135deg, var(--accent), transparent);")
    ]

    /// Pretty-prints CSS with normalized 2-space indentation, clean block spacing, and preserved comments/data URIs.
    static func formatCSS(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        var output = ""
        var indent = 0
        var inString: Character? = nil
        var inComment = false
        var inParen = 0
        let chars = Array(trimmed)
        let count = chars.count
        var i = 0

        func appendIndent() {
            output += String(repeating: "  ", count: max(0, indent))
        }

        func trimTrailingSpaces() {
            while let last = output.last, last == " " || last == "\t" {
                output.removeLast()
            }
        }

        while i < count {
            let ch = chars[i]
            let next: Character? = (i + 1 < count) ? chars[i + 1] : nil

            if inComment {
                output.append(ch)
                if ch == "*" && next == "/" {
                    output.append("/")
                    i += 2
                    inComment = false
                    if i < count {
                        output.append("\n")
                        appendIndent()
                    }
                    continue
                }
                i += 1
                continue
            }

            if let quote = inString {
                output.append(ch)
                if ch == "\\" && next != nil {
                    output.append(next!)
                    i += 2
                    continue
                }
                if ch == quote {
                    inString = nil
                }
                i += 1
                continue
            }

            if ch == "/" && next == "*" {
                trimTrailingSpaces()
                if !output.isEmpty && !output.hasSuffix("\n") {
                    output.append("\n")
                    appendIndent()
                }
                output += "/*"
                inComment = true
                i += 2
                continue
            }

            if ch == "\"" || ch == "'" {
                inString = ch
                output.append(ch)
                i += 1
                continue
            }

            if ch == "(" {
                inParen += 1
                output.append(ch)
                i += 1
                continue
            }
            if ch == ")" {
                inParen = max(0, inParen - 1)
                output.append(ch)
                i += 1
                continue
            }

            if inParen > 0 {
                // Inside url(...) / rgba(...) / linear-gradient(...), preserve literally
                output.append(ch)
                i += 1
                continue
            }

            switch ch {
            case "{":
                trimTrailingSpaces()
                if !output.isEmpty && !output.hasSuffix(" ") && !output.hasSuffix("\n") {
                    output.append(" ")
                }
                output += "{\n"
                indent += 1
                appendIndent()
            case "}":
                trimTrailingSpaces()
                if !output.hasSuffix("\n") {
                    output.append("\n")
                }
                indent = max(0, indent - 1)
                appendIndent()
                output += "}\n"
                if indent == 0 {
                    output.append("\n")
                } else {
                    appendIndent()
                }
            case ";":
                trimTrailingSpaces()
                output += ";\n"
                appendIndent()
            case ":":
                output.append(":")
                // Add a space after property colon inside a declaration block (not pseudo-classes at top level)
                if indent > 0 && next != ":" && next != " " && next != "\n" {
                    output.append(" ")
                }
            case "\n", "\r", "\t", " ":
                if !output.isEmpty && !output.hasSuffix(" ") && !output.hasSuffix("\n") {
                    output.append(" ")
                }
            default:
                output.append(ch)
            }
            i += 1
        }

        // Collapse excessive blank lines & trailing whitespace per line
        let lines = output
            .components(separatedBy: .newlines)
            .map { line -> String in
                var s = line
                while s.last == " " || s.last == "\t" { s.removeLast() }
                return s
            }
        var cleaned: [String] = []
        var prevEmpty = false
        for line in lines {
            let empty = line.isEmpty
            if empty && (cleaned.isEmpty || prevEmpty) { continue }
            cleaned.append(line)
            prevEmpty = empty
        }
        if cleaned.last?.isEmpty == true { cleaned.removeLast() }
        return cleaned.joined(separator: "\n")
    }

    /// Strips `/* ... */` block comments (outside strings / data URIs) and removes redundant empty lines.
    static func stripCommentsAndCompact(_ raw: String) -> String {
        let chars = Array(raw)
        let count = chars.count
        var result = ""
        var inString: Character? = nil
        var inComment = false
        var i = 0

        while i < count {
            let ch = chars[i]
            let next: Character? = (i + 1 < count) ? chars[i + 1] : nil

            if inComment {
                if ch == "*" && next == "/" {
                    inComment = false
                    i += 2
                } else {
                    i += 1
                }
                continue
            }

            if let quote = inString {
                result.append(ch)
                if ch == "\\" && next != nil {
                    result.append(next!)
                    i += 2
                    continue
                }
                if ch == quote { inString = nil }
                i += 1
                continue
            }

            if ch == "\"" || ch == "'" {
                inString = ch
                result.append(ch)
                i += 1
                continue
            }

            if ch == "/" && next == "*" {
                inComment = true
                i += 2
                continue
            }

            result.append(ch)
            i += 1
        }

        return formatCSS(result)
    }

    /// Returns the trimmed source line at a 1-based line number for diagnostic callouts.
    static func lineExcerpt(in css: String, line: Int) -> String? {
        guard line >= 1 else { return nil }
        let lines = css.components(separatedBy: .newlines)
        guard line <= lines.count else { return nil }
        let text = lines[line - 1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return text.count > 72 ? String(text.prefix(72)) + "…" : text
    }
}
