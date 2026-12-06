import SwiftData

/// Shared persistence boundary for file, pasted JSON and Wi-Fi rule imports.
@MainActor
enum ReplaceRuleImporter {
    struct Summary {
        let inserted: Int
        let skipped: Int
        var message: String { "已导入 \(inserted) 条净化规则，跳过 \(skipped) 条重复规则" }
    }
    private struct Identity: Hashable {
        let pattern: String
        let replacement: String
        let isRegex: Bool
        let scope: String
        init(_ rule: ReplaceRuleSnapshot) {
            pattern = rule.pattern
            replacement = rule.replacement
            isRegex = rule.isRegex
            scope = rule.scope
        }
    }

    static func importRules(_ snapshots: [ReplaceRuleSnapshot], into context: ModelContext) throws -> Summary {
        let existing = try context.fetch(FetchDescriptor<ReplaceRule>())
        var known = Set(existing.map { Identity($0.snapshot) })
        var inserted: [ReplaceRule] = []
        for snapshot in snapshots where known.insert(Identity(snapshot)).inserted {
            let rule = ReplaceRule(
                name: snapshot.name, pattern: snapshot.pattern, replacement: snapshot.replacement,
                isRegex: snapshot.isRegex, isEnabled: snapshot.isEnabled, scope: snapshot.scope
            )
            context.insert(rule)
            inserted.append(rule)
        }
        do { try context.save() } catch {
            // Leave unrelated pending edits alone, and do not let failed imports autosave later.
            for rule in inserted { context.delete(rule) }
            throw error
        }
        return Summary(inserted: inserted.count, skipped: snapshots.count - inserted.count)
    }
}
