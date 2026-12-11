import Foundation

extension LegadoRuleEngine {
    // MARK: - Lightweight JSONPath Evaluator

    func isJSONRule(_ rule: String) -> Bool {
        rule.hasPrefix("$.") || rule.hasPrefix("$[") || rule.hasPrefix("@json:") || rule.hasPrefix("json:")
    }

    func evaluateJSONPathList(rule: String, in jsonString: String) -> [String] {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let values = resolveJSONPath(rule, in: root)
        var serialized: [String] = []
        for value in values {
            if let arr = value as? [Any] {
                for item in arr {
                    serialized.append(stringifyJSONValue(item))
                }
            } else {
                serialized.append(stringifyJSONValue(value))
            }
        }
        return serialized
    }

    func evaluateJSONPathString(rule: String, in jsonString: String) -> String {
        guard let data = jsonString.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return ""
        }
        let values = resolveJSONPath(rule, in: root)
        return values.map { stringifyJSONValue($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
    }

    func resolveJSONPath(_ rawPath: String, in root: Any) -> [Any] {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path == "$" { return [root] }
        if path.hasPrefix("$") { path = String(path.dropFirst()) }

        var current: [Any] = [root]
        var cursor = path.startIndex

        while cursor < path.endIndex {
            if path[cursor...].hasPrefix("..") {
                cursor = path.index(cursor, offsetBy: 2)
                let key = readIdentifier(in: path, from: &cursor)
                guard !key.isEmpty else { break }
                current = current.flatMap { collectRecursive(key: key, in: $0) }
                continue
            }

            if path[cursor] == "." {
                cursor = path.index(after: cursor)
                if cursor < path.endIndex && path[cursor] == "*" {
                    cursor = path.index(after: cursor)
                    current = current.flatMap { expandWildcard($0) }
                } else {
                    let key = readIdentifier(in: path, from: &cursor)
                    guard !key.isEmpty else { break }
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            if path[cursor] == "[" {
                cursor = path.index(after: cursor)
                guard let close = findMatchingClosingBracket(in: path, from: cursor) else { break }
                let token = String(path[cursor..<close]).trimmingCharacters(in: .whitespacesAndNewlines)
                cursor = path.index(after: close)

                if token == "*" {
                    current = current.flatMap { expandWildcard($0) }
                } else if token.hasPrefix("?(") && token.hasSuffix(")") {
                    let expr = String(token.dropFirst(2).dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    current = current.flatMap { applyJSONFilter(expr, to: $0) }
                } else if let idx = Int(token) {
                    current = current.compactMap { item -> Any? in
                        guard let arr = item as? [Any] else { return nil }
                        let resolved = idx < 0 ? arr.count + idx : idx
                        return arr.indices.contains(resolved) ? arr[resolved] : nil
                    }
                } else {
                    let key = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\""))
                    current = current.compactMap { ($0 as? [String: Any])?[key] }
                }
                continue
            }

            let key = readIdentifier(in: path, from: &cursor)
            if key.isEmpty { break }
            current = current.compactMap { ($0 as? [String: Any])?[key] }
        }

        return current
    }

    private func findMatchingClosingBracket(in text: String, from start: String.Index) -> String.Index? {
        var idx = start
        var depth = 0
        var quote: Character?
        var escaped = false
        while idx < text.endIndex {
            let ch = text[idx]
            if escaped { escaped = false }
            else if ch == "\\" { escaped = true }
            else if let q = quote {
                if ch == q { quote = nil }
            } else {
                if ch == "'" || ch == "\"" {
                    quote = ch
                } else if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    if depth == 0 { return idx }
                    depth -= 1
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private func applyJSONFilter(_ predicate: String, to node: Any) -> [Any] {
        let candidates: [Any]
        if let arr = node as? [Any] {
            candidates = arr
        } else if node is [String: Any] {
            candidates = [node]
        } else {
            return []
        }
        return candidates.filter { matchesJSONPredicate(predicate, item: $0) }
    }

    private func matchesJSONPredicate(_ predicate: String, item: Any) -> Bool {
        var trimmed = predicate.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("("), trimmed.hasSuffix(")"),
              splitTopLevel(String(trimmed.dropFirst()), token: ")", maximumSplits: 1).last == "" {
            trimmed = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let alternatives = splitTopLevel(trimmed, token: "||")
        if alternatives.count > 1 {
            return alternatives.contains { matchesJSONPredicate($0, item: item) }
        }
        let conjunctions = splitTopLevel(trimmed, token: "&&")
        if conjunctions.count > 1 {
            return conjunctions.allSatisfy { matchesJSONPredicate($0, item: item) }
        }

        let operators = ["==", "!=", ">=", "<=", ">", "<"]
        for op in operators {
            let operands = splitTopLevel(trimmed, token: op, maximumSplits: 1)
            if operands.count == 2 {
                let lhs = operands[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let rhs = operands[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let lhsVal = resolveFilterOperand(lhs, item: item)
                let rhsVal = resolveFilterOperand(rhs, item: item)
                return compareFilterValues(lhsVal, rhsVal, op: op)
            }
        }

        // Bare truthy check e.g. `@.isVip`
        guard let val = resolveFilterOperand(trimmed, item: item) else { return false }
        if val is NSNull { return false }
        if let n = val as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.doubleValue != 0
        }
        if let b = val as? Bool { return b }
        if let s = val as? String { return !s.isEmpty }
        return true
    }

    private func resolveFilterOperand(_ token: String, item: Any) -> Any? {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("@.") {
            let subPath = String(t.dropFirst(2))
            let first = resolveJSONPath(subPath, in: item).first
            return (first is NSNull) ? nil : first
        }
        if t == "@" { return (item is NSNull) ? nil : item }
        if (t.hasPrefix("'") && t.hasSuffix("'")) || (t.hasPrefix("\"") && t.hasSuffix("\"")) {
            return String(t.dropFirst().dropLast())
        }
        if t == "true" { return true }
        if t == "false" { return false }
        if t == "null" { return nil }
        if let num = Double(t) { return NSNumber(value: num) }
        return t
    }

    private func compareFilterValues(_ lhs: Any?, _ rhs: Any?, op: String) -> Bool {
        let cleanLHS: Any? = (lhs is NSNull) ? nil : lhs
        let cleanRHS: Any? = (rhs is NSNull) ? nil : rhs
        if cleanLHS == nil && cleanRHS == nil { return op == "==" }
        guard let lhs = cleanLHS, let rhs = cleanRHS else { return op == "!=" }

        if let ln = asNumericDouble(lhs), let rn = asNumericDouble(rhs) {
            switch op {
            case "==": return ln == rn
            case "!=": return ln != rn
            case ">": return ln > rn
            case ">=": return ln >= rn
            case "<": return ln < rn
            case "<=": return ln <= rn
            default: return false
            }
        }

        let ls = stringifyJSONValue(lhs)
        let rs = stringifyJSONValue(rhs)
        switch op {
        case "==": return ls == rs
        case "!=": return ls != rs
        case ">": return ls > rs
        case ">=": return ls >= rs
        case "<": return ls < rs
        case "<=": return ls <= rs
        default: return false
        }
    }

    private func asNumericDouble(_ value: Any) -> Double? {
        if let n = value as? NSNumber {
            // Distinguish Bool from NSNumber cleanly
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? 1 : 0 }
            return n.doubleValue
        }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private func readIdentifier(in text: String, from cursor: inout String.Index) -> String {
        let start = cursor
        while cursor < text.endIndex, text[cursor] != ".", text[cursor] != "[" {
            cursor = text.index(after: cursor)
        }
        return String(text[start..<cursor])
    }

    private func expandWildcard(_ node: Any) -> [Any] {
        if let arr = node as? [Any] { return arr }
        if let dict = node as? [String: Any] { return Array(dict.values) }
        return []
    }

    private func collectRecursive(key: String, in node: Any) -> [Any] {
        var found: [Any] = []
        if let dict = node as? [String: Any] {
            if let direct = dict[key] { found.append(direct) }
            for value in dict.values {
                found.append(contentsOf: collectRecursive(key: key, in: value))
            }
        } else if let arr = node as? [Any] {
            for item in arr {
                found.append(contentsOf: collectRecursive(key: key, in: item))
            }
        }
        return found
    }

    func stringifyJSONValue(_ value: Any) -> String {
        if value is NSNull { return "" }
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return ""
    }

    func stripPrefix(_ text: String, prefixes: [String]) -> String {
        for p in prefixes {
            if text.hasPrefix(p) {
                return String(text.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return text
    }
}
