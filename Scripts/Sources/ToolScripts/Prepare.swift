import Foundation

/// A folder that holds everything a release needs. Preparing makes it, and publishing
/// checks and publishes it.
struct PreparedUpdate {
    var folder: URL
    var release: Release

    var manifest: URL { folder.appending(path: "Manifest/swiftrip-tools.json") }
    var sources: URL { folder.appending(path: "Manifest/sources.json") }
    var package: URL { folder.appending(path: "Packages/\(release.packageFile)") }
    var releaseNotes: URL { folder.appending(path: "ReleaseNotes/\(release.name).md") }
    var libraryList: URL { folder.appending(path: "LIBRARY_LICENSES.md") }
    /// The commit whose scripts made the package.
    var toolsRevision: URL { folder.appending(path: "tools-revision.txt") }
}

/// A version to prepare, and the commit its source tag must name. The commit is nil if
/// nothing says yet which one that is.
struct WantedSource {
    var version: ReleaseVersion
    var commit: String?
}

extension Context {
    /// The only folder that preparing may replace.
    var preparedFolder: URL { root.appending(path: "PreparedToolUpdate") }

    /// Builds and packages an update into a folder, and publishes nothing.
    @discardableResult
    func prepareUpdate(handbrake: WantedSource, libdvdcss: WantedSource, in folder: URL? = nil) throws -> PreparedUpdate {
        let folder = folder ?? preparedFolder
        let isOwnFolder = folder.standardizedFileURL.path == preparedFolder.standardizedFileURL.path
        // This early check saves the lookups.
        guard isOwnFolder || !isPresent(folder) else {
            throw ScriptError("The output folder already exists, and preparing would replace it: \(folder.path)")
        }
        let release = Release(handbrake: handbrake.version, libdvdcss: libdvdcss.version)
        say("SwiftRip-Tools prepare update")
        say("Output:  \(folder.path)")
        say("Release: \(release.name)")
        let sources = ToolSources(handbrake: try taggedSource(.handbrake, handbrake), libdvdcss: try taggedSource(.libdvdcss, libdvdcss))

        // Something may have made the folder during the lookups. Making it then fails, so
        // only a folder this run made is ever used.
        if isOwnFolder { try removeIfPresent(folder) }
        do {
            try makeFolder(folder.deletingLastPathComponent())
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch {
            throw ScriptError("The output folder could not be made, so nothing was built: \(folder.path)")
        }
        let update = PreparedUpdate(folder: folder, release: release)
        for file in [update.manifest, update.package, update.releaseNotes] { try makeFolder(file.deletingLastPathComponent()) }

        // Uncommitted changes add "-dirty", which publishing refuses.
        let revision = try head(of: root) + (uncommittedChanges().isEmpty ? "" : "-dirty")
        try write(revision + "\n", to: update.toolsRevision)
        try sources.write(to: update.sources)

        try buildTools(from: sources)
        try FileManager.default.copyItem(at: packageTools(builtFrom: sources), to: update.package)
        try FileManager.default.copyItem(at: builtLibraryListFile, to: update.libraryList)
        let manifest = try PackageManifest(release, package: update.package)
        try manifest.write(to: update.manifest)
        try write("\(manifest.sha256)  \(manifest.artifactName)\n", to: update.package.appendingPathExtension("sha256"))
        try write(releaseNotes(for: sources, manifest), to: update.releaseNotes)
        // diff exits with 1 when the files differ, as they should.
        let changes = try capture("diff", ["-u", manifestFile.path, update.manifest.path], allowing: [0, 1])
        try write(changes + "\n", to: folder.appending(path: "manifest.diff"))
        let summary = folder.appending(path: "summary.md")
        try write(self.summary(of: sources, manifest), to: summary)
        say("\nPrepared \(release.name) in \(folder.path)\nSummary: \(summary.path)")
        return update
    }

    /// The commit that a version's SwiftRip source tag names, which must be the wanted one if
    /// that is known. A tag that has moved is an error.
    private func taggedSource(_ tool: Tool, _ wanted: WantedSource) throws -> PinnedSource {
        let tag = Release.sourceTag(tool, wanted.version)
        let tagged: String?
        do {
            tagged = try commit(ofTag: tag, in: repositories[tool].swiftRip)
        } catch {
            throw ScriptError("Could not look up the \(tool.name) source tag \(tag), so it may or may not exist.")
        }
        guard let found = tagged else {
            throw ScriptError("The \(tool.name) source tag does not exist: \(tag)\nMake it with sync-sources before preparing.")
        }
        if let expected = wanted.commit, expected != found {
            throw ScriptError("\(tool.name) source tag \(tag) does not name the expected commit.\nExpected: \(expected)\nTag:      \(found)")
        }
        say("\(tool.name) \(wanted.version): \(tag) at \(found)")
        return PinnedSource(version: wanted.version, commit: found)
    }

    /// Stops unless each of these sources is still what its SwiftRip source tag names.
    func requireSourceTags(of sources: ToolSources) throws {
        for tool in Tool.allCases {
            _ = try taggedSource(tool, WantedSource(version: sources[tool].version, commit: sources[tool].commit))
        }
    }

    func releaseNotes(for sources: ToolSources, _ manifest: PackageManifest) -> String {
        """
        # HandBrake \(sources.handbrake.version) + libdvdcss \(sources.libdvdcss.version)

        Prepared SwiftRip-Tools package set for SwiftRip.app.

        ## Components

        - HandBrakeCLI: \(sources.handbrake.version), which contains [other free libraries](https://github.com/\(Settings.repository)/blob/\(manifest.version)/LIBRARY_LICENSES.md)
        - libdvdcss: \(sources.libdvdcss.version)

        ## Assets

        - `\(manifest.artifactName)`
          - SHA-256: `\(manifest.sha256)`

        ## Provenance

        - Upstream HandBrake: \(sources.handbrake.version)
        - SwiftRip-HandBrake fork tag: `\(Release.sourceTag(.handbrake, sources.handbrake.version))`
        - SwiftRip-HandBrake pinned commit: `\(sources.handbrake.commit)`
        - SwiftRip libdvdcss source tag: `\(Release.sourceTag(.libdvdcss, sources.libdvdcss.version))`
        - SwiftRip libdvdcss pinned commit: `\(sources.libdvdcss.commit)`

        The generated manifests pin the candidate release asset URLs and SHA-256 checksums. The assets are published after the build and verification steps succeed.

        """
    }

    private func summary(of sources: ToolSources, _ manifest: PackageManifest) -> String {
        """
        # SwiftRip-Tools Prepared Update

        ## Requested Update

        - HandBrake: \(sources.handbrake.version)
        - HandBrake fork tag: `\(Release.sourceTag(.handbrake, sources.handbrake.version))`
        - HandBrake fork commit: `\(sources.handbrake.commit)`
        - libdvdcss: \(sources.libdvdcss.version)
        - libdvdcss source tag: `\(Release.sourceTag(.libdvdcss, sources.libdvdcss.version))`
        - libdvdcss source commit: `\(sources.libdvdcss.commit)`
        - Candidate release tag: `\(manifest.version)`

        ## Packages

        | Package | SHA-256 |
        | --- | --- |
        | `\(manifest.artifactName)` | `\(manifest.sha256)` |

        ## Generated Files

        - `Manifest/swiftrip-tools.json`
        - `Manifest/sources.json`
        - `tools-revision.txt`
        - `ReleaseNotes/\(manifest.version).md`
        - `LIBRARY_LICENSES.md`
        - `manifest.diff`
        - Candidate package tarballs under `Packages/`

        ## Release Flow

        `publish` commits both generated manifests and the library list, publishes the package
        release tagged at that commit, and pushes it to SwiftRip-Tools. The automatic update
        then tells SwiftRip, which opens a pull request that takes the package.

        """
    }
}
