import Foundation

extension Context {
    /// Runs Git for a source repository and returns what it printed. It never waits for a
    /// password, or for a stalled server, and tries a failed request three times.
    func askSourceRepository(_ arguments: [String]) throws -> String {
        let patient = setting(["GIT_TERMINAL_PROMPT": "0"])
        for delay in [5, 10, nil] {
            do {
                return try patient.capture("git", [
                    "-c", "http.connectTimeout=20", "-c", "http.lowSpeedLimit=1", "-c", "http.lowSpeedTime=20",
                ] + arguments)
            } catch {
                guard let delay else { break }
                warn("The Git request failed; trying again in \(delay)s.")
                wait(delay)
            }
        }
        throw ScriptError("The Git request failed after 3 attempts.")
    }

    /// The commit that a repository's tag names, or nil if it has no such tag. Throws if the
    /// repository could not be asked, which says nothing about the tag.
    func commit(ofTag tag: String, in repository: String) throws -> String? {
        let listing = try askSourceRepository(["ls-remote", "--tags", repository, "refs/tags/\(tag)", "refs/tags/\(tag)^{}"])
        // Git lists an annotated tag first and then, as ^{}, the commit it names.
        return listing.split(separator: "\n").last?.split(separator: "\t").first.map(String.init)
    }

    func head(of checkout: URL) throws -> String {
        try capture("git", ["-C", checkout.path, "rev-parse", "HEAD"])
    }

    /// Returns a folder holding exactly the pinned commit. A copy that is already there is
    /// used again, unless files in it were changed or added: the build would not match its
    /// recorded source. A build itself changes and adds none. Finder's files are harmless.
    func preparePinnedSource(_ tool: Tool, _ source: PinnedSource) throws -> URL {
        let folder = root.appending(path: "Source/\(tool.name)-\(source.version)-swiftrip")
        let repository = folder.appending(path: ".git")
        if isPresent(repository) {
            say("Using existing source: \(folder.path)")
            let changes = try capture("git", ["-C", folder.path, "status", "--porcelain", "--untracked-files=all",
                                              "--", ".", ":(exclude,glob)**/.DS_Store"])
            guard changes.isEmpty else {
                throw ScriptError("""
                    These \(tool.name) source files were changed or added. Move the folder away to build the pinned source:
                    \(folder.path)
                    \(changes)
                    """)
            }
            if try head(of: folder) != source.commit {
                say("Existing \(tool.name) source is not the pinned commit; getting it again...")
                try FileManager.default.removeItem(at: folder)
            }
        } else if isPresent(folder) {
            say("Removing a \(tool.name) source folder that is not a Git checkout: \(folder.path)")
            try FileManager.default.removeItem(at: folder)
        }

        if !isPresent(repository) {
            say("Cloning SwiftRip \(tool.name) source...")
            try makeFolder(folder.deletingLastPathComponent())
            try run("git", ["clone", "--depth", "1", "--branch", Release.sourceTag(tool, source.version),
                            repositories[tool].swiftRip, folder.path])
        }
        let found = try head(of: folder)
        guard found == source.commit else {
            throw ScriptError("The \(tool.name) source is at \(found), not at the pinned \(source.commit).")
        }
        return folder
    }
}
