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

        // Everything is prepared here, and takes its final place only once it is checked.
        let files = FileManager.default
        let staging = root.appending(path: "Artifacts/fetch.\(UUID().uuidString)")
        let previous = staging.appending(path: "previous")
        try makeFolder(staging)
        defer {
            // Puts the earlier tools back if the new ones did not take their place. If even
            // that fails, they stay in the staging folder.
            if isPresent(previous), !isPresent(artifacts) { try? files.moveItem(at: previous, to: artifacts) }
            if !isPresent(previous) || isPresent(artifacts) { try? files.removeItem(at: staging) }
        }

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
            guard try status(of: "curl", ["-fL", manifest.url, "-o", download.path]) == 0 else {
                throw PackageUnavailable(description: "The package could not be downloaded: \(manifest.url)")
            }
            try requirePinned(download)
            try makeFolder(package.deletingLastPathComponent())
            try files.moveItem(at: download, to: package)
        }

        let restored = staging.appending(path: Settings.toolFolder)
        try run("tar", ["-xzf", package.path, "-C", staging.path])
        try verifyTools(in: restored)
        if isPresent(artifacts) { try files.moveItem(at: artifacts, to: previous) }
        try files.moveItem(at: restored, to: artifacts)
        say("\nThe pinned tools are in \(artifacts.path)")
    }
}
