import Foundation

extension Context {
    /// Checks the tracked files as they are in the working folder. It builds nothing.
    func validateRepository() throws {
        say("Checking whitespace...")
        // Compares with an empty tree, so it reads every tracked file. A plain diff is empty
        // on a clean checkout, which is what CI has.
        try run("git", ["diff", "--check", capture("git", ["hash-object", "-t", "tree", "/dev/null"])])

        say("Checking generated artifacts are not tracked...")
        // Everything .gitignore covers is generated, and only adding it by force tracks it.
        let generated = try capture("git", ["ls-files", "--cached", "--ignored", "--exclude-from=.gitignore"])
        guard generated.isEmpty else {
            throw ScriptError("Files that .gitignore covers are tracked:\n\(generated)")
        }

        say("Checking shell script syntax...")
        for script in try capture("git", ["ls-files", "*.zsh"]).split(separator: "\n") {
            try run("/bin/zsh", ["-n", String(script)])
        }

        say("Checking the manifests...")
        let manifest = try PackageManifest(contentsOf: manifestFile)
        guard manifest.url.hasPrefix(Release.addressPrefix) else {
            throw ScriptError("The manifest URL must point at \(Settings.repository) release assets: \(manifest.url)")
        }
        // A package from before the macOS 27 minimum has no -macos- part in its version.
        let sources = try pinnedSources(), pinned = sources.release.versions
        guard manifest.version == pinned || manifest.version.hasPrefix("\(pinned)-macos-") else {
            throw ScriptError("The manifest names package \(manifest.version), but the source pins are \(pinned).")
        }
        say("Checking the library list...")
        try requireLibraryList(libraryListFile, for: sources.handbrake.commit)
        say("SwiftRip-Tools repository validation passed.")
    }
}
