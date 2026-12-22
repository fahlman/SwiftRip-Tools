import Foundation

/// The pinned package could not be downloaded. Any other failure to fetch it means that a
/// package is there but cannot be trusted or used.
struct PackageUnavailable: Error, CustomStringConvertible {
    let description: String
}

extension Context {
    /// Puts the pinned package's tools in Artifacts, or tools built from the pinned sources
    /// if the package cannot be downloaded.
    func bootstrapTools(forcingBuild: Bool = false) throws {
        say("SwiftRip-Tools bootstrap")
        // Tools that are already there do not say which package they came from, so the pinned
        // one is restored every time. A package already downloaded is not downloaded again.
        if !forcingBuild {
            do {
                return try fetchPinnedPackage()
            } catch let error as PackageUnavailable {
                warn("\(error)\nBuilding the tools instead...")
            }
        }
        try buildTools(from: pinnedSources())
    }

    /// Downloads the pinned package, unless it is already in Packages, and replaces the tools
    /// in Artifacts with the ones in it once they are checked.
    func fetchPinnedPackage() throws {
        let manifest = try PackageManifest(contentsOf: manifestFile)
        let package = root.appending(path: "Packages/\(manifest.artifactName)")
        say("SwiftRip-Tools fetch")
        say("Version: \(manifest.version)")
        say("Package: \(package.path)")

        func requirePinned(_ file: URL) throws {
            let found = try sha256(of: file)
            guard found == manifest.sha256 else {
                throw ScriptError("""
                    SwiftRip-Tools package checksum mismatch: \(file.path)
                    Expected: \(manifest.sha256)
                    Actual:   \(found)
                    """)
            }
        }
        try replaceTools { tools in
            let staging = tools.deletingLastPathComponent()
            if isPresent(package) {
                say("Using the package that is already downloaded.")
                do {
                    try requirePinned(package)
                } catch let error as ScriptError {
                    throw ScriptError("\(error)\nIt may be a local rebuild. Move it away to download the pinned package.")
                }
            } else {
                say("Downloading the package...")
                let download = staging.appending(path: "download")
                do {
                    _ = try self.download([manifest.url, "-o", download.path])
                } catch {
                    throw PackageUnavailable(description: "The package could not be downloaded: \(manifest.url)\n\(error)")
                }
                try requirePinned(download)
                try makeFolder(package.deletingLastPathComponent())
                try FileManager.default.moveItem(at: download, to: package)
            }
            try run("tar", ["-xzf", package.path, "-C", staging.path])
        }
        say("\nThe pinned tools are in \(artifacts.path)")
    }

    /// Replaces the tools in Artifacts with the ones that `make` puts in the folder it is
    /// given, which does not exist yet, once they are verified. If anything fails, the
    /// earlier tools stay. Like Build, this is for one run at a time.
    func replaceTools(verifying: Bool = true, _ make: (URL) throws -> Void) throws {
        let staging = root.appending(path: "Artifacts/replacing")
        let previous = staging.appending(path: "previous")
        func clearUp() throws {
            // If the earlier tools cannot be put back, they stay in the staging folder.
            if isPresent(previous), !isPresent(artifacts) { try FileManager.default.moveItem(at: previous, to: artifacts) }
            try removeIfPresent(staging)
        }
        // An earlier run that was killed could not do this itself.
        try clearUp()
        try makeFolder(staging)
        defer { try? clearUp() }

        let tools = staging.appending(path: Settings.toolFolder)
        try make(tools)
        if verifying { try verifyTools(in: tools) }
        if isPresent(artifacts) { try FileManager.default.moveItem(at: artifacts, to: previous) }
        try FileManager.default.moveItem(at: tools, to: artifacts)
    }
}
