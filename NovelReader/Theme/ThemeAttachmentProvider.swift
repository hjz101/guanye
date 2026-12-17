import Foundation

/// Lifecycle protocol implemented by companion stores bound to a `ThemePack` ID
/// (launch animations, loading animations, ambient soundscapes).
@MainActor
protocol ThemeAttachmentProvider: AnyObject {
    func unbindAttachment(forThemePackID packID: String)
    func exclusiveCustomAttachmentIDs(forThemePackID packID: String, packName: String) -> [String]
    @discardableResult
    func deleteCustomAttachments(ids: [String]) -> Int
}

extension LaunchAnimationStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindAnimation(nil, forThemePackID: packID)
    }

    func exclusiveCustomAttachmentIDs(forThemePackID packID: String, packName: String) -> [String] {
        let customIDs = Set(customItems.map(\.id))
        let otherBound = Set(themeBindings.filter { $0.key != packID }.values)
        var matched: [String] = []
        if let boundID = themeBindings[packID], customIDs.contains(boundID), !otherBound.contains(boundID) {
            matched.append(boundID)
        }
        let prefix = packName.isEmpty ? "" : "\(packName) · "
        if !prefix.isEmpty {
            for item in customItems where item.name.hasPrefix(prefix) && !otherBound.contains(item.id) && !matched.contains(item.id) {
                matched.append(item.id)
            }
        }
        return matched
    }

    @discardableResult
    func deleteCustomAttachments(ids: [String]) -> Int {
        var removed = 0
        for id in ids where customItems.contains(where: { $0.id == id }) {
            deleteCustomItem(id: id)
            removed += 1
        }
        return removed
    }
}

extension LoadingAnimationStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindAnimation(nil, forThemePackID: packID)
    }

    func exclusiveCustomAttachmentIDs(forThemePackID packID: String, packName: String) -> [String] {
        let customIDs = Set(customItems.map(\.id))
        let otherBound = Set(themeBindings.filter { $0.key != packID }.values)
        var matched: [String] = []
        if let boundID = themeBindings[packID], customIDs.contains(boundID), !otherBound.contains(boundID) {
            matched.append(boundID)
        }
        let prefix = packName.isEmpty ? "" : "\(packName) · "
        if !prefix.isEmpty {
            for item in customItems where item.name.hasPrefix(prefix) && !otherBound.contains(item.id) && !matched.contains(item.id) {
                matched.append(item.id)
            }
        }
        return matched
    }

    @discardableResult
    func deleteCustomAttachments(ids: [String]) -> Int {
        var removed = 0
        for id in ids where customItems.contains(where: { $0.id == id }) {
            deleteCustomItem(id: id)
            removed += 1
        }
        return removed
    }
}

extension AmbientSoundStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindSound(nil, forThemePackID: packID)
    }

    func exclusiveCustomAttachmentIDs(forThemePackID packID: String, packName: String) -> [String] {
        let customIDs = Set(customItems.map(\.id))
        let otherBound = Set(themeBindings.filter { $0.key != packID }.values)
        var matched: [String] = []
        if let boundID = themeBindings[packID], customIDs.contains(boundID), !otherBound.contains(boundID) {
            matched.append(boundID)
        }
        let prefix = packName.isEmpty ? "" : "\(packName) · "
        if !prefix.isEmpty {
            for item in customItems where item.name.hasPrefix(prefix) && !otherBound.contains(item.id) && !matched.contains(item.id) {
                matched.append(item.id)
            }
        }
        return matched
    }

    @discardableResult
    func deleteCustomAttachments(ids: [String]) -> Int {
        var removed = 0
        for id in ids {
            if let item = customItems.first(where: { $0.id == id }) {
                deleteCustomSound(item)
                removed += 1
            }
        }
        return removed
    }
}

/// Coordinates cleanup across all companion attachment stores when a theme pack is deleted or a staged import is discarded.
@MainActor
enum ThemeAttachmentRegistry {
    struct CustomAttachmentSnapshot {
        let entries: [(provider: any ThemeAttachmentProvider, ids: [String])]
        var totalCount: Int { entries.reduce(0) { $0 + $1.ids.count } }
    }

    static var defaultProviders: [any ThemeAttachmentProvider] {
        [
            LaunchAnimationStore.shared,
            LoadingAnimationStore.shared,
            AmbientSoundStore.shared
        ]
    }

    static func unbindAll(
        forThemePackID packID: String,
        providers: [any ThemeAttachmentProvider]? = nil
    ) {
        for provider in (providers ?? defaultProviders) {
            provider.unbindAttachment(forThemePackID: packID)
        }
    }

    static func exclusiveCustomAttachmentSnapshot(
        forThemePackID packID: String,
        packName: String,
        providers: [any ThemeAttachmentProvider]? = nil
    ) -> CustomAttachmentSnapshot {
        let resolved = (providers ?? defaultProviders).map { provider in
            (provider: provider, ids: provider.exclusiveCustomAttachmentIDs(forThemePackID: packID, packName: packName))
        }
        return CustomAttachmentSnapshot(entries: resolved)
    }

    @discardableResult
    static func deleteSnapshot(_ snapshot: CustomAttachmentSnapshot) -> Int {
        snapshot.entries.reduce(0) { acc, entry in
            acc + (entry.ids.isEmpty ? 0 : entry.provider.deleteCustomAttachments(ids: entry.ids))
        }
    }
}
