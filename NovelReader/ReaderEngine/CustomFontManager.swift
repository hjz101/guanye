import CoreText
import Foundation
import UIKit

struct ImportedFont: Identifiable, Codable, Hashable, Sendable {
    var id: String { postScriptName }
    let displayName: String
    let postScriptName: String
    let fileName: String
}

/// Manages user-imported `.ttf` / `.otf` fonts stored under Application Support/NovelReader/Fonts
/// and dynamically registers them into CoreText/UIKit without any third-party dependency.
enum CustomFontManager {
    private static let manifestKey = "reader.importedFonts.v1"

    static var fontsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("NovelReader/Fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func listImportedFonts(defaults: UserDefaults = .standard, directory: URL? = nil) -> [ImportedFont] {
        let dir = directory ?? fontsDirectory
        guard let data = defaults.data(forKey: manifestKey),
              let list = try? JSONDecoder().decode([ImportedFont].self, from: data) else {
            return []
        }
        return list.filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.fileName).path) }
    }

    static func fontFileURL(
        forPostScriptName postScriptName: String,
        directory: URL? = nil,
        defaults: UserDefaults = .standard
    ) -> URL? {
        let dir = directory ?? fontsDirectory
        guard let match = listImportedFonts(defaults: defaults, directory: dir)
            .first(where: { $0.postScriptName == postScriptName }) else {
            return nil
        }
        let url = dir.appendingPathComponent(match.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Registers all persisted custom fonts synchronously.
    static func registerAllStoredFonts(defaults: UserDefaults = .standard) {
        for font in listImportedFonts(defaults: defaults) {
            let fileURL = fontsDirectory.appendingPathComponent(font.fileName)
            CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, nil)
        }
    }

    /// Registers active custom fonts synchronously before frame 0 so saved typography renders immediately,
    /// and defers remaining imported fonts to a background utility task to keep cold launch fast.
    static func registerStoredFontsForLaunch(
        priorityPostScriptNames: Set<String>,
        defaults: UserDefaults = .standard,
        directory: URL? = nil
    ) {
        let dir = directory ?? fontsDirectory
        let all = listImportedFonts(defaults: defaults, directory: dir)
        guard !all.isEmpty else { return }

        var deferredURLs: [URL] = []
        for font in all {
            let fileURL = dir.appendingPathComponent(font.fileName)
            if priorityPostScriptNames.contains(font.postScriptName) {
                CTFontManagerRegisterFontsForURL(fileURL as CFURL, .process, nil)
            } else {
                deferredURLs.append(fileURL)
            }
        }
        guard !deferredURLs.isEmpty else { return }
        Task.detached(priority: .utility) {
            for url in deferredURLs {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
    }

    static func importFont(from sourceURL: URL, directory: URL? = nil, defaults: UserDefaults = .standard) throws -> ImportedFont {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let ext = sourceURL.pathExtension.lowercased()
        guard ext == "ttf" || ext == "otf" || ext == "ttc" else {
            throw BookProviderError.parseError("仅支持导入 .ttf / .otf / .ttc 字体文件")
        }

        let targetDir = directory ?? fontsDirectory
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        // Inspect font metadata before copying
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(sourceURL as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else {
            throw BookProviderError.parseError("无法解析该字体文件，可能已损坏")
        }

        let psName = (CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String)
            ?? sourceURL.deletingPathExtension().lastPathComponent
        let displayName = (CTFontDescriptorCopyAttribute(first, kCTFontDisplayNameAttribute) as? String)
            ?? (CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String)
            ?? sourceURL.deletingPathExtension().lastPathComponent

        // Replace any existing registration/file for the same PostScript name before copying,
        // so repeated imports leave exactly one registered file and one manifest entry.
        for existing in listImportedFonts(defaults: defaults, directory: targetDir).filter({ $0.postScriptName == psName }) {
            deleteFont(existing, directory: targetDir, defaults: defaults)
        }

        let safeFileName = "\(UUID().uuidString.prefix(8))_\(sourceURL.lastPathComponent)"
        let destURL = targetDir.appendingPathComponent(safeFileName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)

        var cfError: Unmanaged<CFError>?
        let registered = CTFontManagerRegisterFontsForURL(destURL as CFURL, .process, &cfError)
        if !registered {
            let error = cfError?.takeRetainedValue()
            let code = error.map { Int(CFErrorGetCode($0)) }
            // Tolerate both same-URL (`alreadyRegistered` = 105) and same-PostScript-name
            // (`duplicatedName` = 305, logged as `GSFont: "<name>" already exists`) so re-importing
            // a theme/font already registered in-process succeeds; a genuine failure must not leave
            // an orphaned copy on disk.
            let isAlreadyRegistered = code == CTFontManagerError.alreadyRegistered.rawValue
                || code == CTFontManagerError.duplicatedName.rawValue
            if !isAlreadyRegistered {
                let reason = error?.localizedDescription ?? "系统注册失败"
                try? FileManager.default.removeItem(at: destURL)
                throw BookProviderError.parseError("字体注册失败：\(reason)")
            }
        }

        let imported = ImportedFont(displayName: displayName, postScriptName: psName, fileName: safeFileName)
        var current = listImportedFonts(defaults: defaults, directory: targetDir).filter { $0.postScriptName != psName }
        current.append(imported)
        if let encoded = try? JSONEncoder().encode(current) {
            defaults.set(encoded, forKey: manifestKey)
        }
        return imported
    }

    /// Imports a font only if no font with the same PostScript name is already installed,
    /// returning `(font, isNewlyImported)` so staged `.qtheme` previews never overwrite or delete pre-installed user fonts.
    static func importFontIfNew(
        from sourceURL: URL,
        directory: URL? = nil,
        defaults: UserDefaults = .standard
    ) throws -> (font: ImportedFont, isNewlyImported: Bool) {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let targetDir = directory ?? fontsDirectory
        if let descriptors = CTFontManagerCreateFontDescriptorsFromURL(sourceURL as CFURL) as? [CTFontDescriptor],
           let first = descriptors.first {
            let psName = (CTFontDescriptorCopyAttribute(first, kCTFontNameAttribute) as? String)
                ?? sourceURL.deletingPathExtension().lastPathComponent
            if let existing = listImportedFonts(defaults: defaults, directory: targetDir)
                .first(where: { $0.postScriptName == psName }) {
                return (existing, false)
            }
        }
        let imported = try importFont(from: sourceURL, directory: directory, defaults: defaults)
        return (imported, true)
    }

    static func deleteFont(
        _ font: ImportedFont,
        directory: URL? = nil,
        defaults: UserDefaults = .standard
    ) {
        let fileURL = (directory ?? fontsDirectory).appendingPathComponent(font.fileName)
        CTFontManagerUnregisterFontsForURL(fileURL as CFURL, .process, nil)
        try? FileManager.default.removeItem(at: fileURL)

        let remaining = listImportedFonts(defaults: defaults, directory: directory).filter { $0.postScriptName != font.postScriptName }
        if let encoded = try? JSONEncoder().encode(remaining) {
            defaults.set(encoded, forKey: manifestKey)
        }
    }
}
