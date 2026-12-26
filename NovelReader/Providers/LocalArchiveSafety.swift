import Foundation
import ZIPFoundation

/// Shared ZIP security for imported archives (EPUB, CBZ).
///
/// ZIP metadata can lie about size and type, so every archive is bounded before any byte is written:
/// entry count, per-file size, total size, compression ratio, symlinks, and path escape.
enum LocalArchiveSafety {
    static let maximumEntryCount = 10_000
    static let maximumFileBytes: UInt64 = 64 * 1024 * 1024
    static let maximumTotalBytes: UInt64 = 256 * 1024 * 1024
    /// A single entry may not expand more than this multiple of its compressed size (zip bomb).
    static let maximumCompressionRatio: Double = 200

    struct Limits: Sendable {
        var maxEntryCount: Int = LocalArchiveSafety.maximumEntryCount
        var maxFileBytes: UInt64 = LocalArchiveSafety.maximumFileBytes
        var maxTotalBytes: UInt64 = LocalArchiveSafety.maximumTotalBytes
        var maxCompressionRatio: Double = LocalArchiveSafety.maximumCompressionRatio
        var ratioThresholdBytes: UInt64 = 1024 * 1024
    }

    static func preflight(_ archive: Archive, destination: URL, limits: Limits = Limits()) throws {
        var total: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            guard count <= limits.maxEntryCount, entry.type != .symlink,
                  entry.uncompressedSize <= limits.maxFileBytes,
                  entry.uncompressedSize <= limits.maxTotalBytes - total,
                  entry.uncompressedSize <= limits.ratioThresholdBytes
                    || Double(entry.uncompressedSize) <= Double(max(1, entry.compressedSize)) * limits.maxCompressionRatio else {
                throw BookProviderError.invalidEPUB("压缩包超过安全限制或包含符号链接")
            }
            _ = try sandboxedURL(entry.path, relativeTo: destination, root: destination,
                                 percentEncoded: false, allowRoot: entry.type == .directory)
            total += entry.uncompressedSize
        }
    }

    static func extract(_ archive: Archive, to root: URL, limits: Limits = Limits()) throws {
        let manager = FileManager.default
        var totalWritten: UInt64 = 0
        for entry in archive {
            let target = try sandboxedURL(entry.path, relativeTo: root, root: root,
                                          percentEncoded: false, allowRoot: entry.type == .directory)
            if entry.type == .directory {
                try manager.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard !manager.fileExists(atPath: target.path),
                  manager.createFile(atPath: target.path, contents: nil) else {
                throw BookProviderError.invalidEPUB("压缩包包含重复或不可写文件")
            }
            let file = try FileHandle(forWritingTo: target)
            defer { try? file.close() }
            var written: UInt64 = 0
            let denom = Double(max(1, entry.compressedSize))
            let checksum = try archive.extract(entry) { chunk in
                let chunkBytes = UInt64(chunk.count)
                guard chunkBytes <= entry.uncompressedSize - written,
                      chunkBytes <= limits.maxTotalBytes - totalWritten else {
                    throw BookProviderError.invalidEPUB("实际解压大小超过安全上限")
                }
                let nextWritten = written + chunkBytes
                if nextWritten > limits.ratioThresholdBytes && Double(nextWritten) > denom * limits.maxCompressionRatio {
                    throw BookProviderError.invalidEPUB("压缩包实际解压压缩比异常")
                }
                written = nextWritten
                totalWritten += chunkBytes
                try file.write(contentsOf: chunk)
            }
            guard written == entry.uncompressedSize, checksum == entry.checksum else {
                throw BookProviderError.invalidEPUB("文件长度或校验和无效")
            }
        }
    }

    /// Canonicalizes a file URL even when leaf path components do not exist yet,
    /// resolving symlinks on the deepest existing ancestor so iOS `/private/var`
    /// and `/var` never diverge between an existing root and a not-yet-extracted entry.
    static func canonicalPath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        let fm = FileManager.default
        var current = standardized
        var tail: [String] = []
        while !fm.fileExists(atPath: current.path) {
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { break }
            tail.append(current.lastPathComponent)
            current = parent
        }
        var resolved = current.resolvingSymlinksInPath()
        for component in tail.reversed() {
            resolved.appendPathComponent(component)
        }
        return resolved.standardizedFileURL.path
    }

    /// Resolves an archive path inside `directory`, rejecting absolute paths, backslashes and escapes.
    static func sandboxedURL(
        _ reference: String, relativeTo directory: URL, root: URL,
        percentEncoded: Bool = true, allowRoot: Bool = false,
        canonicalRootPath: String? = nil
    ) throws -> URL {
        let path: String
        if percentEncoded {
            // Strip #fragment and ?query first, and tolerate unencoded UTF-8 / spaces
            // commonly emitted by Chinese EPUB tools while still blocking URI schemes and escapes.
            let withoutFragment = reference.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? reference
            let rawPath = withoutFragment.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? withoutFragment
            guard !rawPath.hasPrefix("//") else {
                throw BookProviderError.invalidEPUB("非法压缩包链接")
            }
            if let colon = rawPath.firstIndex(of: ":"), !rawPath[..<colon].contains("/") {
                throw BookProviderError.invalidEPUB("非法压缩包链接")
            }
            if let components = URLComponents(string: reference),
               components.scheme == nil,
               components.host == nil,
               let decoded = components.percentEncodedPath.removingPercentEncoding {
                path = decoded
            } else {
                path = rawPath.removingPercentEncoding ?? rawPath
            }
        } else {
            path = reference
        }
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0") else {
            throw BookProviderError.invalidEPUB("非法压缩包路径")
        }
        let resolvedPath = canonicalPath(for: directory.appendingPathComponent(path))
        let rootPath = canonicalRootPath ?? canonicalPath(for: root)
        guard resolvedPath.hasPrefix(rootPath + "/") || (allowRoot && resolvedPath == rootPath) else {
            throw BookProviderError.invalidEPUB("压缩包路径超出书籍目录")
        }
        return URL(fileURLWithPath: resolvedPath)
    }
}
