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
        let sources = try pinnedSources()
        guard manifest.isPackage(of: sources) else {
            throw ScriptError("The manifest names package \(manifest.version), but the source pins are \(sources.release.versions).")
        }
        say("Checking the library list...")
        try requireLibraryList(libraryListFile, for: sources.handbrake)
        say("SwiftRip-Tools repository validation passed.")
    }
}
