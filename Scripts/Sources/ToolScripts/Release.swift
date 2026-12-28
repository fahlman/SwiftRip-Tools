import CryptoKit
import Foundation

/// A release's version: two to four numbers, such as 1.11.2.
struct ReleaseVersion: Comparable, CustomStringConvertible {
    /// The version as written, which is what tags and packages are named for.
    let description: String
    private let numbers: [Int]

    init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil }
        guard (2...4).contains(parts.count), numbers.count == parts.count else { return nil }
        description = text
        self.numbers = numbers + Array(repeating: 0, count: 4 - numbers.count)
    }

    static func == (left: Self, right: Self) -> Bool { left.numbers == right.numbers }
    static func < (left: Self, right: Self) -> Bool { left.numbers.lexicographicallyPrecedes(right.numbers) }
}

/// One tool's source: a version, and the commit its SwiftRip tag must name.
struct PinnedSource {
    var version: ReleaseVersion
    var commit: String

    /// True for a commit's full ID, which names that commit and nothing else.
    static func isCommit(_ text: String) -> Bool {
        text.count == 40 && text.allSatisfy { "0123456789abcdef".contains($0) }
    }
}

/// The sources of both tools, as Manifest/sources.json records them.
struct ToolSources {
    var handbrake: PinnedSource
    var libdvdcss: PinnedSource

    subscript(tool: Tool) -> PinnedSource {
        switch tool {
        case .handbrake: handbrake
        case .libdvdcss: libdvdcss
        }
    }

    var release: Release { Release(handbrake: handbrake.version, libdvdcss: libdvdcss.version) }

    init(handbrake: PinnedSource, libdvdcss: PinnedSource) {
        self.handbrake = handbrake
        self.libdvdcss = libdvdcss
    }

    init(contentsOf file: URL) throws {
        struct Written: Decodable {
            struct Source: Decodable { var version: String; var commit: String }
            var handbrake: Source
            var libdvdcss: Source
        }
        let written = try readJSON(Written.self, from: file, "source pins")
        func source(_ tool: Tool, _ written: Written.Source) throws -> PinnedSource {
            guard let version = ReleaseVersion(written.version) else {
                throw ScriptError("Invalid \(tool.name) version in \(file.path): \"\(written.version)\"")
            }
            guard PinnedSource.isCommit(written.commit) else {
                throw ScriptError("Not a full \(tool.name) commit in \(file.path): \"\(written.commit)\"")
            }
            return PinnedSource(version: version, commit: written.commit)
        }
        handbrake = try source(.handbrake, written.handbrake)
        libdvdcss = try source(.libdvdcss, written.libdvdcss)
    }

    func write(to file: URL) throws {
        // Written by hand to keep the layout people read. Neither value can hold a
        // character that JSON escapes.
        try ToolScripts.write("""
            {
              "handbrake": {
                "version": "\(handbrake.version)",
                "commit": "\(handbrake.commit)"
              },
              "libdvdcss": {
                "version": "\(libdvdcss.version)",
                "commit": "\(libdvdcss.commit)"
              }
            }

            """, to: file)
    }
}

/// The names that follow from the two tools' versions.
struct Release {
    var handbrake: ReleaseVersion
    var libdvdcss: ReleaseVersion

    /// The package's version, and the name of its release and tag. It includes the
    /// minimum macOS, so rebuilding the same tools for a newer macOS publishes a new
    /// release instead of replacing a package that SwiftRip pins by checksum.
    var name: String { "\(versions)-macos-\(Settings.minimumMacOS)" }
    var versions: String { "handbrake-\(handbrake)-libdvdcss-\(libdvdcss)" }
    var packageFile: String { "swiftrip-tools-\(Settings.toolFolder)-\(name).tar.gz" }
    var packageAddress: String { "\(Self.addressPrefix)\(name)/\(packageFile)" }

    static let addressPrefix = "https://github.com/\(Settings.repository)/releases/download/"

    static func sourceTag(_ tool: Tool, _ version: ReleaseVersion) -> String {
        "swiftrip-\(tool.name.lowercased())-\(version)"
    }
}

/// The published package, as Manifest/swiftrip-tools.json records it for SwiftRip.
struct PackageManifest: Decodable, Equatable {
    var version: String
    var artifactName: String
    var url: String
    var sha256: String

    init(_ release: Release, package: URL) throws {
        version = release.name
        artifactName = release.packageFile
        url = release.packageAddress
        sha256 = try ToolScripts.sha256(of: package)
    }

    init(contentsOf file: URL) throws {
        self = try readJSON(PackageManifest.self, from: file, "package manifest")
    }

    /// True if the package's name gives these sources' versions, whatever minimum macOS it was
    /// built for. A package from before the macOS 27 minimum has no -macos- part in its name.
    func isPackage(of sources: ToolSources) -> Bool {
        version == sources.release.versions || version.hasPrefix("\(sources.release.versions)-macos-")
    }

    func write(to file: URL) throws {
        // As for the sources: the layout people read, and nothing that JSON escapes.
        try ToolScripts.write("""
            {
              "version": "\(version)",
              "artifactName": "\(artifactName)",
              "url": "\(url)",
              "sha256": "\(sha256)"
            }

            """, to: file)
    }
}

func sha256(of file: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
}

extension Context {
    var sourcesFile: URL { root.appending(path: "Manifest/sources.json") }
    var manifestFile: URL { root.appending(path: "Manifest/swiftrip-tools.json") }
    var artifacts: URL { root.appending(path: "Artifacts/\(Settings.toolFolder)") }

    /// The sources this repository pins.
    func pinnedSources() throws -> ToolSources { try ToolSources(contentsOf: sourcesFile) }
}
