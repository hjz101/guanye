import Foundation

/// Lifecycle protocol implemented by companion stores bound to a `ThemePack` ID
/// (launch animations, loading animations, ambient soundscapes).
@MainActor
protocol ThemeAttachmentProvider: AnyObject {
    func unbindAttachment(forThemePackID packID: String)
}

extension LaunchAnimationStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindAnimation(nil, forThemePackID: packID)
    }
}

extension LoadingAnimationStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindAnimation(nil, forThemePackID: packID)
    }
}

extension AmbientSoundStore: ThemeAttachmentProvider {
    func unbindAttachment(forThemePackID packID: String) {
        bindSound(nil, forThemePackID: packID)
    }
}

/// Coordinates cleanup across all companion attachment stores when a theme pack is deleted or a staged import is discarded.
@MainActor
enum ThemeAttachmentRegistry {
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
}
